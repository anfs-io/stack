# frozen_string_literal: true

module Bosun
  # A stub agm for the coordinator's and headless mode's tests: a bash script (BOSUN_AGM points
  # at it) that answers session show, claim and release from files, and runs agm __listen's
  # answers in order. Every call is logged.
  module FakeAgm
    SCRIPT = <<~BASH
      dir=$(dirname "$0")/../agm
      echo "$*" >> "$dir/calls"
      case "$1 $2 $3" in
        "--json session show") cat "$dir/show.json"; exit "$(cat "$dir/show.status" 2>/dev/null || echo 0)" ;;
        "session claim --kind") cat "$dir/take.out" 2>/dev/null; exit "$(cat "$dir/take.status" 2>/dev/null || echo 0)" ;;
        "session release --claim") exit 0 ;;
        "__listen --claim "*)
          n=$(( $(cat "$dir/listen.n" 2>/dev/null || echo 0) + 1 )); echo "$n" > "$dir/listen.n"
          trap 'echo "killed $n" >> "$dir/calls"; exit 143' TERM
          echo "listening $n" >> "$dir/calls"
          if [ -f "$dir/listen.$n" ]; then source "$dir/listen.$n"; fi
          sleep 30 & wait $!; exit 0 ;;
        "message send --to") exit 0 ;;
        "hook run before-edit"|"hook run start") exit 0 ;;
      esac
      exit 1
    BASH

    # Writes the stub; +harness+ is what session show says the space chooses.
    def fake_agm(harness: "bosun", take: ["9f1c2d3e-claim", 0], listens: [])
      dir = File.join(tmp, "agm")
      FileUtils.mkdir_p(dir)
      File.write(File.join(dir, "show.json"),
                 JSON.generate({space: "acme", space_id: "acme-id-1", harness: harness, status: "none"}))
      File.write(File.join(dir, "show.status"), "1") # no live holder
      File.write(File.join(dir, "take.out"), "#{take[0]}\n")
      File.write(File.join(dir, "take.status"), take[1].to_s)
      listens.each_with_index { |body, i| File.write(File.join(dir, "listen.#{i + 1}"), body) }
      write("space.yml", "name: acme\n")
      stub("agm", SCRIPT)
    end

    def agm_calls
      path = File.join(tmp, "agm", "calls")
      File.exist?(path) ? File.readlines(path, chomp: true) : []
    end
  end
end
