#!/usr/bin/env bats
# telemetry's shipped dashboards (dashboards/): they load with no prompt (datasources by the
# provisioned uids, no __inputs, no datasource variables), each is mounted, the vendored ones
# are pinned. Static: no Grafana. Run: bats containers/telemetry/tests </dev/null

DEF="$BATS_TEST_DIRNAME/.."

@test "dashboards: each parses, has a unique uid, names only the provisioned datasources" {
  run python3 -I - "$DEF" <<'PY'
import glob, json, os, re, sys
d = sys.argv[1]
ok = {"tempo", "victoriametrics", "victorialogs", "grafana", "-- Grafana --"}
uids, bad = {}, []
for f in sorted(glob.glob(os.path.join(d, "dashboards", "*", "*.json"))):
    name = os.path.relpath(f, d)
    j = json.load(open(f))
    if j.get("uid") in uids:
        bad.append(f"{name}: uid {j.get('uid')} also {uids[j['uid']]}")
    uids[j.get("uid")] = name
    if "__inputs" in j:
        bad.append(f"{name}: __inputs (Grafana would prompt)")
    if any(v.get("type") == "datasource" for v in j.get("templating", {}).get("list", [])):
        bad.append(f"{name}: a datasource variable")
    def walk(o):
        if isinstance(o, dict):
            for k, v in o.items():
                if k == "datasource" and v is not None:
                    uid = v.get("uid") if isinstance(v, dict) else v
                    if uid not in ok:
                        bad.append(f"{name}: datasource {uid!r}")
                else:
                    walk(v)
        elif isinstance(o, list):
            for v in o:
                walk(v)
    walk(j)
print(len(uids))
print("\n".join(bad))
sys.exit(1 if bad else 0)
PY
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ "${lines[0]}" -eq 6 ]
}

@test "dashboards: every file is mounted for the site provider, and every mount is a file" {
  local f rel
  for f in "$DEF"/dashboards/*/*.json; do
    rel="${f#"$DEF"/}"
    grep -q -- "- ./$rel:/var/lib/grafana/anfs-dashboards/" "$DEF/compose.yml" || { echo "not mounted: $rel"; false; }
  done
  while read -r rel; do
    [ -f "$DEF/$rel" ] || { echo "mounted, not there: $rel"; false; }
  done < <(sed -n 's#^ *- \./\(dashboards/[^:]*\):/var/lib/grafana/anfs-dashboards/.*#\1#p' "$DEF/compose.yml")
  grep -q 'path: /var/lib/grafana/anfs-dashboards' "$DEF/grafana-dashboards.yaml"
}

@test "dashboards: the datasources' uids are the ones the dashboards name" {
  grep -qx '    uid: victoriametrics' "$DEF/grafana-datasource-victoriametrics.yaml"
  grep -qx '    uid: victorialogs' "$DEF/grafana-datasource-victorialogs.yaml"
  grep -qx '    uid: tempo' "$DEF/grafana-datasource-tempo.yaml"
}

@test "dashboards: the vendored ones are pinned (sources.json: url at a ref, sha256, licence), the rest ours" {
  run python3 -I - "$DEF" <<'PY'
import glob, json, os, re, sys
d = sys.argv[1]
src = json.load(open(os.path.join(d, "dashboards", "sources.json")))["dashboards"]
bad = []
for s in src:
    if not os.path.isfile(os.path.join(d, "dashboards", s["file"])):
        bad.append(f"{s['file']}: missing")
    if not re.fullmatch(r"[0-9a-f]{64}", s.get("sha256", "")):
        bad.append(f"{s['file']}: no sha256")
    if not s.get("ref") or s["ref"] not in s.get("url", ""):
        bad.append(f"{s['file']}: url not at its ref")
    if not s.get("license"):
        bad.append(f"{s['file']}: no licence")
    if s["file"].startswith("telemetry/victoriametrics") and "VM_TAG's" not in s.get("version", ""):
        bad.append(f"{s['file']}: not at VM_TAG")
ours = {os.path.relpath(f, os.path.join(d, "dashboards")) for f in glob.glob(os.path.join(d, "dashboards", "*", "*.json"))} - {s["file"] for s in src}
for f in sorted(ours):
    if not json.load(open(os.path.join(d, "dashboards", f)))["uid"].startswith("anfs-"):
        bad.append(f"{f}: ours, and its uid is not anfs-*")
print("\n".join(bad))
sys.exit(1 if bad else 0)
PY
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  # the pins match the image tags
  grep -q "/v$(sed -n 's/^VM_TAG=v//p' "$DEF/.env.schema")/" "$DEF/dashboards/sources.json"
  grep -q "/v$(sed -n 's/^VL_TAG=v//p' "$DEF/.env.schema")/" "$DEF/dashboards/sources.json"
}

@test "dashboards: vendor's fix makes a datasource variable the provisioned VictoriaMetrics" {
  mkdir -p "$BATS_TEST_TMPDIR/up"
  cat > "$BATS_TEST_TMPDIR/up/x.json" <<'J'
{"__inputs": [{"name": "DS"}], "id": 7, "uid": "x", "templating": {"list": [{"name": "ds", "type": "datasource", "query": "prometheus"}, {"name": "job", "type": "query", "datasource": {"uid": "$ds"}}]},
 "panels": [{"datasource": {"type": "prometheus", "uid": "${ds}"}, "links": [{"url": "/d/x?var-job=a&var-ds=$ds&z"}], "targets": [{"datasource": "$ds"}]}]}
J
  run python3 -I -B -c 'import importlib.machinery, importlib.util, json, sys
l = importlib.machinery.SourceFileLoader("vendor", sys.argv[1]); m = importlib.util.module_from_spec(importlib.util.spec_from_loader("vendor", l)); l.exec_module(m)
print(json.dumps(m.fix(json.load(open(sys.argv[2]))), sort_keys=True))' "$DEF/dashboards/vendor" "$BATS_TEST_TMPDIR/up/x.json"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ "$output" = '{"id": null, "panels": [{"datasource": {"type": "prometheus", "uid": "victoriametrics"}, "links": [{"url": "/d/x?var-job=a&z"}], "targets": [{"datasource": {"type": "prometheus", "uid": "victoriametrics"}}]}], "templating": {"list": [{"datasource": {"type": "prometheus", "uid": "victoriametrics"}, "name": "job", "type": "query"}]}, "uid": "x"}' ]
}

@test "dashboards/check: no Grafana there is exit 2, said" {
  run python3 -I "$DEF/dashboards/check" --url http://127.0.0.1:9
  [ "$status" -eq 2 ]
  [[ "$output" == *"Grafana does not answer at http://127.0.0.1:9"* ]]
}
