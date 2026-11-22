# cm: the layers. Each tool built on cm (chm, csm, ctm) registers with a file its package ships,
# ~/.local/lib/cm.d/<package>/layer: KEY=value lines, read and never sourced,
#
#   CM_LAYER_TOOL=chm        the command
#   CM_LAYER_ORDER=10        where it comes in the site's order: hosts before services before tenants
#   CM_LAYER_TITLE=hosts     what it owns, one word for a person
#
# cm status reads them to find the layers installed. Sourced by cm.sh; functions only.

# The directory the layers register in: ~/.local/lib/cm.d (ANFS_LIB_ROOT's, when anfs set it)
cm_layers_dir() {
  printf '%s\n' "${ANFS_LIB_ROOT:-$HOME/.local/lib}/cm.d"
}

# The layers installed: one line each, `order tool title`, by order (then tool). A file without
# a tool, or with an order that is not a number, is warned about and left out.
cm_layers() {
  local f line key value tool order title
  {
    for f in "$(cm_layers_dir)"/*/layer; do
      [[ -f "$f" ]] || continue
      tool="" order="" title=""
      while IFS= read -r line || [[ -n "$line" ]]; do
        line="${line#"${line%%[![:space:]]*}"}"
        [[ -n "$line" && "$line" != \#* && "$line" == *=* ]] || continue
        line="${line#export }"
        key="${line%%=*}" value="${line#*=}"
        value="${value%"${value##*[![:space:]]}"}"
        if [[ "$value" =~ ^\"(.*)\"$ || "$value" =~ ^\'(.*)\'$ ]]; then value="${BASH_REMATCH[1]}"; fi
        case "$key" in
          CM_LAYER_TOOL) tool="$value" ;;
          CM_LAYER_ORDER) order="$value" ;;
          CM_LAYER_TITLE) title="$value" ;;
        esac
      done < "$f"
      if [[ ! "$tool" =~ ^[a-z][a-z0-9-]*$ || ! "$order" =~ ^[0-9]+$ ]]; then
        anfs_warn "$(anfs_display "$f"): CM_LAYER_TOOL and a numeric CM_LAYER_ORDER are needed; left out"
        continue
      fi
      printf '%s %s %s\n' "$order" "$tool" "${title:-$tool}"
    done
  } | sort -k1,1n -k2,2
}
