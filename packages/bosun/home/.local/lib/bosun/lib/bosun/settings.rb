# frozen_string_literal: true

require_relative "state"

module Bosun
  # Every setting in one place: where each value came from, and session-only changes made with
  # /settings. Agents read from here at the start of each turn, so a change applies next turn.
  #
  # Values come from, highest first: the command line, the environment, bosun.local.env (this
  # machine's), bosun.env (shipped by the package), the built-in default. Both files are in
  # State.config_dir and hold NAME=value lines; they are read, never sourced. The API key is
  # never a setting: the Anthropic client takes ANTHROPIC_API_KEY (or ANTHROPIC_AUTH_TOKEN, or
  # an `ant auth login` profile) from the environment itself.
  class Settings
    FILES = %w[bosun.local.env bosun.env].freeze # the first wins
    SECRETS = %w[ANTHROPIC_API_KEY ANTHROPIC_AUTH_TOKEN].freeze

    # name => [kind, default]. Kinds: :int (positive), :string, :bool, :secret (from the
    # environment only, shown masked) and :fixed (read-only while running).
    SPEC = {
      "BOSUN_MODEL" => [:string, "claude-haiku-5-5"],
      "BOSUN_MAX_STEPS" => [:int, 25],
      "BOSUN_PHASE_MAX_STEPS" => [:int, 12],
      "BOSUN_MAX_TOKENS" => [:int, 300_000],
      "BOSUN_COMPACT_AT" => [:int, 90_000],
      "BOSUN_MAX_RESULT" => [:int, 20_000],
      "BOSUN_MAX_OUTPUT" => [:int, 32_000],
      "BOSUN_LOG" => [:bool, false],
      "ANTHROPIC_BASE_URL" => [:string, nil],
      "ANTHROPIC_API_KEY" => [:secret, nil],
      "yolo" => [:bool, false],
      "root" => [:fixed, nil],
      "toolset" => [:fixed, nil]
    }.freeze

    # The settings a file or the environment can give (the rest come from the command line).
    FILE_SETTINGS = SPEC.keys.grep(/\A[A-Z]/).freeze
    EDITABLE = SPEC.reject { |_, (kind, _)| %i[secret fixed].include?(kind) }.keys.freeze

    # Reads bosun.env and bosun.local.env, then the environment, and records where each value
    # came from. +flags+ holds command-line values such as yolo, root, toolset and BOSUN_MODEL
    # (--model). Warns (on stderr) about a key in a file, an unknown name or a bad line.
    def self.load(flags, env: ENV, dir: State.config_dir)
      files = FILES.to_h { |f| [f, read_file(File.join(dir, f))] }
      raw = {}
      sources = {}
      SPEC.each_key do |name|
        source, value =
          if flags.key?(name) then ["command line", flags[name]]
          elsif SPEC[name][0] == :secret then env[name].to_s.empty? ? ["default", nil] : ["environment", env[name]]
          elsif !env[name].to_s.empty? then ["environment", env[name]]
          elsif (file = files.find { |_, h| !h[name].to_s.empty? }&.first) then [file, files[file][name]]
          else ["default", nil]
          end
        sources[name] = source
        raw[name] = value
      end
      new(raw, sources)
    end

    # A settings file as {name => value}. Lines are NAME=value, # comments or blank; a value
    # may be quoted, and a leading ~/ (or a value ~) is the home folder. Nothing is evaluated.
    def self.read_file(path)
      return {} unless File.file?(path)

      name = File.basename(path)
      File.readlines(path, chomp: true).each_with_index.with_object({}) do |(line, i), values|
        line = line.strip
        next if line.empty? || line.start_with?("#")

        match = line.match(/\A(?:export\s+)?([A-Za-z_][A-Za-z0-9_]*)\s*=\s*(.*)\z/)
        unless match
          warn "warning: #{name}:#{i + 1}: not NAME=value, ignored"
          next
        end
        key, value = match.captures
        if SECRETS.include?(key)
          warn "warning: #{name} holds #{key}, ignored: the key comes from the environment only"
        elsif !FILE_SETTINGS.include?(key)
          warn "warning: #{name}:#{i + 1}: unknown setting #{key}, ignored"
        else
          values[key] = expand(unquote(value))
        end
      end
    end

    def self.unquote(value)
      if (m = value.match(/\A"(.*)"\z/) || value.match(/\A'(.*)'\z/)) then m[1]
      else value
      end
    end

    def self.expand(value)
      return Dir.home if value == "~"

      value.start_with?("~/") ? File.join(Dir.home, value[2..]) : value
    end

    def initialize(raw, sources = Hash.new("default"))
      @sources = sources
      @values = SPEC.to_h do |name, (kind, default)|
        value = raw[name]
        [name, value.nil? || value == "" ? default : cast(name, kind, value)]
      end
    end

    def [](name) = @values.fetch(name)

    # The SDK client, rebuilt after the base URL changes. Its credential is the client's own
    # choice (ANTHROPIC_API_KEY, ANTHROPIC_AUTH_TOKEN, or a profile from `ant auth login`).
    def client
      @client ||= Anthropic::Client.new(**{base_url: self["ANTHROPIC_BASE_URL"]}.compact)
    end

    # Why no request could be sent (no credential, or the client can't be built), as one line;
    # nil when the client is ready.
    def credential_problem
      c = client
      return nil if c.api_key || c.auth_token || c.credentials

      "no Anthropic credential: set ANTHROPIC_API_KEY (or ANTHROPIC_AUTH_TOKEN) in the environment, " \
        "or sign in with `ant auth login`"
    rescue StandardError => e
      "the Anthropic client can't be built: #{e.message}"
    end

    # Changes a setting for this session; "default" restores the built-in default. Returns the
    # new value; raises ArgumentError if the name is unknown or read-only, or the value doesn't fit.
    def set(name, raw)
      raise ArgumentError, "unknown setting #{name}" unless SPEC.key?(name)

      kind, default = SPEC[name]
      raise ArgumentError, "#{name} can't be changed while running" unless EDITABLE.include?(name)
      raise ArgumentError, "give a value for #{name} (or \"default\")" if raw.to_s.strip.empty?

      @values[name] = raw == "default" ? default : cast(name, kind, raw)
      @sources[name] = "session"
      @client = nil if name == "ANTHROPIC_BASE_URL"
      @values[name]
    end

    # [name, shown value, source, editable?] for each setting.
    def rows = SPEC.keys.map { |name| [name, show(name), @sources[name], EDITABLE.include?(name)] }

    # A value as /settings shows it: the key masked, booleans as on/off.
    def show(name)
      value = @values[name]
      if value.nil? then name == "toolset" ? "(none)" : "(unset)"
      elsif SPEC[name][0] == :secret then mask(value)
      elsif SPEC[name][0] == :bool then value ? "on" : "off"
      else value.to_s
      end
    end

    private

    def cast(name, kind, raw)
      case kind
      when :int
        n = Integer(raw.to_s.delete("_"), exception: false)
        raise ArgumentError, "#{name} must be a positive whole number" unless n&.positive?

        n
      when :bool
        return raw if [true, false].include?(raw)

        case raw.to_s.downcase
        when "on", "true", "yes", "1" then true
        when "off", "false", "no", "0" then false
        else raise ArgumentError, "#{name} must be on or off"
        end
      else raw.to_s
      end
    end

    def mask(key) = key.length > 12 ? "#{key[0, 7]}…#{key[-4..]}" : "…"
  end
end
