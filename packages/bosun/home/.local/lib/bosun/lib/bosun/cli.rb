# frozen_string_literal: true

require "optparse"
require "securerandom"

module Bosun
  # The command line: parse it, load the settings, build the agent, then run the REPL at a
  # terminal or headless (--headless, or stdin not a terminal).
  module CLI
    # An add-on toolset is a module with TOOLS and a prompt method whose text is added to the
    # system prompt. The global tools (files, shell, skills) are always loaded.
    TOOLSETS = {"tasks" => :Tasks}.freeze
    USAGE = "usage: bosun [--root DIR] [--model MODEL] [--toolset #{TOOLSETS.keys.join("|")}] [--yolo] [--headless]".freeze

    module_function

    # Runs bosun; returns the exit status.
    def main(argv, stdin: $stdin)
      flags = parse(argv.dup)
      return flags if flags.is_a?(Integer)

      root = flags.delete("root") || Dir.pwd
      return fail!("--root: #{root} is not a directory") unless File.directory?(root)

      Workspace.root = root
      headless = flags.delete("headless") || !stdin.tty?
      settings = Settings.load(flags.merge("root" => Workspace.root))
      problem = settings.credential_problem
      return fail!(problem) if problem

      mark_environment!
      run(settings, headless: headless, stdin: stdin)
    rescue ArgumentError => e # a setting of the wrong kind
      fail!(e.message)
    end

    # The command-line flags as settings names, or an exit status (--help, a bad flag).
    def parse(argv)
      flags = {}
      parser = OptionParser.new do |o|
        o.banner = USAGE
        o.on("--root DIR", "Workspace root (default: the current directory)") { |d| flags["root"] = d }
        o.on("--model MODEL", "The model for this run (BOSUN_MODEL)") { |m| flags["BOSUN_MODEL"] = m }
        o.on("--toolset NAME", TOOLSETS.keys, "Add a toolset to the global tools") { |t| flags["toolset"] = t }
        o.on("--yolo", "Run destructive tools without asking") { flags["yolo"] = true }
        o.on("--headless", "No prompts: input from stdin, tools run without asking (also when stdin " \
                           "is not a terminal)") { flags["headless"] = true }
        o.on("-h", "--help", "Show this help") do
          puts o.help
          return 0
        end
      end
      parser.parse!(argv)
      return fail!("unexpected arguments: #{argv.join(" ")}\n#{parser.help}", status: 2) unless argv.empty?

      flags
    rescue OptionParser::ParseError => e
      fail!("#{e.message}\n#{parser.help}", status: 2)
    end

    # Every command the tools run carries these: agm refuses a guard skip from an agent, and
    # events name the actor bosun:<8 of the session id>.
    def mark_environment!(env = ENV)
      env["AGM_AGENT"] = "bosun"
      env["DSM_AGENT"] = "bosun"
      env["BOSUN"] = "1"
      env["BOSUN_SESSION_ID"] = SecureRandom.uuid
    end

    def run(settings, headless:, stdin:)
      addon = settings["toolset"] && Bosun.const_get(TOOLSETS.fetch(settings["toolset"]))
      tools = Coding::TOOLS + Skills::TOOLS + (addon ? addon::TOOLS : [])
      Skills.scan.last.each { |folder, why| warn "skill #{folder} skipped: #{why}" }
      context = SpaceContext.load(Workspace.root)
      guard = Guard.new
      coordinator = Coordinator.new(root: Workspace.root) if headless
      tools += [Ask.new(root: Workspace.root).tool] if headless
      extra = headless ? -> { " #{Headless::PROMPT}#{coordinator.prompt}" } : -> { "" }
      gate = headless ? Gate.new(yolo: -> { true }) : Gate.new(yolo: -> { settings["yolo"] })

      commands = nil # assigned below; the request log reaches the current session through it
      # With BOSUN_LOG on, every model call (phases' too) is appended to the session's log.
      log_request = ->(params, message) { commands.session.log(params, message) if settings["BOSUN_LOG"] }
      # A phase is a fresh Agent: the lead's tools minus run_phase, its own budget, output indented.
      spawn = lambda do
        Agent.new(settings: settings, gate: gate, guard: guard, tools: Registry.new(tools),
                  system: Prompt.builder(role: Phases::PHASE_PROMPT, addon: addon, extra: extra, context: context),
                  steps_setting: "BOSUN_PHASE_MAX_STEPS", indent: "#{Term::CYAN}│#{Term::RESET} ",
                  on_request: log_request)
      end
      agent = nil # assigned below; the phase tool reaches it when it runs
      count_phase = ->(phase_budget) { agent.budget&.merge(phase_budget, phase: true) }
      agent = Agent.new(
        settings: settings, gate: gate, guard: guard, on_request: log_request,
        system: Prompt.builder(role: Phases::LEAD_PROMPT, addon: addon, extra: extra, context: context),
        tools: Registry.new(tools + [Phases.build_tool(on_done: count_phase, &spawn)])
      )
      messages = []
      commands = Commands.new(agent: agent, messages: messages, settings: settings)

      if headless
        quiet = Float(ENV.fetch("BOSUN_INPUT_QUIET", ""), exception: false) || 0.3
        $stdout.sync = true
        Headless.new(agent: agent, commands: commands, messages: messages, input: stdin,
                     coordinator: coordinator, quiet: quiet).run
      else
        if settings["yolo"]
          warn "\e[41;97;1m --yolo: destructive tools (#{tools.select(&:destructive?).map(&:name).join(", ")}) " \
               "run WITHOUT asking \e[0m"
        end
        REPL.new(agent: agent, commands: commands, messages: messages).run
      end
    end

    def fail!(message, status: 1)
      warn "bosun: #{message}"
      status
    end
  end
end
