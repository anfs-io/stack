# volume.sh — sourced by bind and unbind: reading and writing the blueprints the worker reads,
# in ${PCM_VOLUMES_HOME}/authentik/blueprints (mounted :U at /blueprints/custom).
#
# Rootless podman on Linux: :U chowns the directory to the container's user, which is a subuid
# on the host (uid 1000 in the container is 100999 here), so the host user can't create files in
# it. Every access goes through the user namespace (podman unshare), as stack/postgres's upgrade
# and pcm's own remove do; the file is given the directory's owner and mode 0600 (it can hold a
# client secret). macOS's podman machine maps the volume to the user: plain commands, 0644.

# A command on the volume, as its owner
as_owner() {
  if [[ "$(uname -s)" == Linux ]]; then podman unshare "$@"; else "$@"; fi
}

# The volume's file $1 on stdout; false when there is none
vol_read() {
  as_owner test -f "$1" || return 1
  as_owner cat "$1"
}

# Puts host file $1 at the volume's $2 (atomically: a sibling, then mv), readable by the worker
vol_place() {
  if [[ "$(uname -s)" == Linux ]]; then
    podman unshare sh -c 'cp "$1" "$2.pcm-new" && chown --reference="${2%/*}" "$2.pcm-new" &&
      chmod 600 "$2.pcm-new" && mv -f "$2.pcm-new" "$2"' sh "$1" "$2"
  else
    cp "$1" "$2.pcm-new" && chmod 644 "$2.pcm-new" && mv -f "$2.pcm-new" "$2"
  fi
}
