"""The cluster role's telemetry filter: Proxmox's metric server and notification webhook, as the
site's telemetry (cim_telemetry, sh/telemetry.sh) declares them, against what the cluster has.

  cluster_telemetry(t, servers, server, webhooks, matchers, reachable=True)

t         cim_telemetry: {kind, address, otlp_http_port, vl_http_port, site, environment,
          metric_server, webhook, ...}, {} when the site declares none
servers   pvesh get /cluster/metrics/server (a list: id, type, ...)
server    pvesh get /cluster/metrics/server/<ID> (cim's, its whole configuration), {} when none
webhooks  pvesh get /cluster/notifications/endpoints/webhook (a list: name, url, method, ...)
matchers  pvesh get /cluster/notifications/matchers (a list: name, target, ...)
reachable whether the collector answers at <address>:<otlp_http_port> from the node (the play's
          wait_for). PVE tests an OpenTelemetry server's connection on every create and set, a
          disabled one's too (pve-manager PVE/Status/OpenTelemetry.pm's test_connection overrides
          Plugin.pm's, which skips a disabled server's): while the collector does not answer
          (the cluster layer runs before the services layer applies telemetry), the metric server
          is neither made nor set, a note says so, and the next cim cluster apply does it

Returns {lines: [[sign, what]], notes, problems (verify: every line), run: [[argv]...] (the pvesh
commands an apply runs, in order), refused: [...] (what an apply will not change: it fails)}. cim's objects are named ID (the
metric server), HOOK (the webhook endpoint) and MATCH (its matcher, to HOOK: PVE keeps endpoints
and matchers in one namespace, so they cannot share a name); the endpoint and matcher carry the
comment cim. A pcm-telemetry receiver gets both; any other (the telemetry kind makes its own
metric server through the API), or none, takes away what cim made.

The metric server: type opentelemetry, OTLP/HTTP JSON to <address>:<otlp_http_port>/v1/metrics,
gzip, resource attributes cim.site and deployment.environment (site.yml's; left out when it says
none). The webhook: a POST of each notification (backups, fencing, replication, updates) to
VictoriaLogs' JSON-lines endpoint, one log line, its message the notification's, its stream
source=proxmox + the node's hostname. Proxmox's API takes the body and each header's value in
base64.
"""

import base64
import json
from urllib.parse import quote

ID = "cim-otlp"
HOOK = "cim-events"
MATCH = "cim-events-all"
MARK = "cim"

# The webhook's body: Proxmox's Handlebars template (escape: a JSON string's; json: a value as
# JSON), one JSON line for VictoriaLogs
BODY = ('{"source":"proxmox","severity":"{{ severity }}","title":"{{ escape title }}",'
        '"message":"{{ escape message }}","fields":{{ json fields }}}')


def b64(s):
    return base64.b64encode(s.encode()).decode()


def unb64(s):
    try:
        return base64.b64decode(str(s), validate=True).decode()
    except Exception:
        return None


def attributes(t):
    a = {"cim.site": t.get("site", "")}
    if t.get("environment"):
        a["deployment.environment"] = t["environment"]
    return b64(json.dumps(a, sort_keys=True, separators=(",", ":")))


def want_server(t):
    return {
        "server": t["address"], "port": str(t.get("otlp_http_port", 4318)),
        "otel-protocol": "http", "otel-path": "/v1/metrics", "otel-compression": "gzip",
        "otel-timeout": "5", "otel-resource-attributes": attributes(t),
    }


def hook_url(t):
    q = "_stream_fields=" + quote("source,fields.hostname", safe="") + "&_msg_field=message"
    return f"http://{t['address']}:{t.get('vl_http_port', 9428)}/insert/jsonline?{q}"


def want_hook(t):
    return {"url": hook_url(t), "method": "post", "body": b64(BODY),
            "header": ["name=Content-Type,value=" + b64("application/json")], "comment": MARK}


def same_body(have, want_b64):
    have = str(have or "")
    return have == want_b64 or have == unb64(want_b64) or unb64(have) == unb64(want_b64)


def header_list(h):
    if h is None:
        return []
    return [str(x) for x in (h if isinstance(h, list) else [h])]


def args(d, skip=()):
    out = []
    for k, v in d.items():
        if k in skip:
            continue
        for x in (v if isinstance(v, list) else [v]):
            out += [f"--{k}", str(x)]
    return out


def cluster_telemetry(t, servers, server, webhooks, matchers, reachable=True):
    t = t or {}
    servers, webhooks, matchers = servers or [], webhooks or [], matchers or []
    server = server or {}
    lines, notes, run, refused = [], [], [], []
    ours = t.get("kind") == "pcm-telemetry" and bool(t.get("address"))
    have_srv = next((s for s in servers if s.get("id") == ID), None)
    have_hook = next((w for w in webhooks if w.get("name") == HOOK), None)
    have_match = next((m for m in matchers if m.get("name") == MATCH), None)

    if ours:
        want = want_server(t)
        where = f"{t['address']}:{want['port']}"
        wait = (f"metric server {ID} waits for the site's telemetry ({where} does not answer from the cluster; "
                f"PVE tests the connection on create and set): the next cim cluster apply {{}} it")
        if have_srv is None and not reachable:
            notes.append(wait.format("makes"))
        elif have_srv is None:
            lines.append(["+", f"metric server {ID}: OpenTelemetry to {where}/v1/metrics, every node's"])
            run.append(["pvesh", "create", f"/cluster/metrics/server/{ID}", "--type", "opentelemetry"] + args(want))
        elif have_srv.get("type") != "opentelemetry":
            lines.append(["~", f"metric server {ID} is {have_srv.get('type')}, not opentelemetry: refused (pvesh delete /cluster/metrics/server/{ID})"])
            refused.append(f"metric server {ID} is {have_srv.get('type')}, not opentelemetry: cim does not "
                           f"change another kind's; remove it (pvesh delete /cluster/metrics/server/{ID}), then apply")
        else:
            cfg = {**have_srv, **server}
            diff = {k: v for k, v in want.items() if str(cfg.get(k, "")) != v}
            disabled = str(cfg.get("disable", "0")) in ("1", "true")
            if (diff or disabled) and not reachable:
                notes.append(wait.format("sets"))
            elif diff or disabled:
                what = ", ".join(sorted(diff)) + (" (disabled)" if disabled else "")
                lines.append(["~", f"metric server {ID}: {what.strip(', ')} to {where}"])
                run.append(["pvesh", "set", f"/cluster/metrics/server/{ID}"] + args(diff)
                           + (["--disable", "0"] if disabled else []))
    elif have_srv is not None:
        lines.append(["-", f"metric server {ID}: the site's telemetry is no longer pcm-telemetry"])
        run.append(["pvesh", "delete", f"/cluster/metrics/server/{ID}"])

    if ours and t.get("webhook", True):
        want = want_hook(t)
        if have_hook is None:
            lines.append(["+", f"notification webhook {HOOK}: every notification to VictoriaLogs ({want['url'].split('?')[0]})"])
            run.append(["pvesh", "create", "/cluster/notifications/endpoints/webhook", "--name", HOOK] + args(want))
        else:
            diff = [k for k in ("url", "method", "comment") if str(have_hook.get(k, "")) != want[k]]
            # compared when the API lists them (unverified: whether its list carries body and header)
            if "body" in have_hook and not same_body(have_hook.get("body"), want["body"]):
                diff.append("body")
            if "header" in have_hook and not any(h.startswith("name=Content-Type,") for h in header_list(have_hook["header"])):
                diff.append("header")
            if str(have_hook.get("disable", "0")) in ("1", "true"):
                diff.append("disable")
            if diff:
                lines.append(["~", f"notification webhook {HOOK}: {', '.join(diff)}"])
                run.append(["pvesh", "set", f"/cluster/notifications/endpoints/webhook/{HOOK}"] + args(want)
                           + (["--disable", "0"] if "disable" in diff else []))
        if have_match is None:
            lines.append(["+", f"notification matcher {MATCH}: every notification to {HOOK}"])
            run.append(["pvesh", "create", "/cluster/notifications/matchers", "--name", MATCH, "--target", HOOK, "--comment", MARK])
        else:
            targets = have_match.get("target") or []
            targets = targets if isinstance(targets, list) else [targets]
            if HOOK not in targets or str(have_match.get("disable", "0")) in ("1", "true"):
                lines.append(["~", f"notification matcher {MATCH}: to {HOOK}, enabled"])
                run.append(["pvesh", "set", f"/cluster/notifications/matchers/{MATCH}", "--target", HOOK, "--disable", "0"])
    else:
        # only what carries cim's comment is cim's to take away
        if have_match is not None and have_match.get("comment") == MARK:
            lines.append(["-", f"notification matcher {MATCH}: the site's telemetry is no longer pcm-telemetry"])
            run.append(["pvesh", "delete", f"/cluster/notifications/matchers/{MATCH}"])
        if have_hook is not None and have_hook.get("comment") == MARK:
            lines.append(["-", f"notification webhook {HOOK}: the site's telemetry is no longer pcm-telemetry"])
            run.append(["pvesh", "delete", f"/cluster/notifications/endpoints/webhook/{HOOK}"])

    if t and not ours:
        notes.append("the site's telemetry is a telemetry entry (an address elsewhere): its metric server is the "
                     "entry's own (cim service apply); the cluster sets no webhook for it")
    return {"lines": lines, "notes": notes, "problems": [w for _, w in lines], "run": run, "refused": refused}


class FilterModule:
    def filters(self):
        return {"cluster_telemetry": cluster_telemetry}
