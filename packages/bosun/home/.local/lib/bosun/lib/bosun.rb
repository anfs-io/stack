# frozen_string_literal: true

require "anthropic"

# bosun: a coding agent in plain Ruby on the official anthropic gem, which agm can run as a
# space's coordinator.
module Bosun
end

require_relative "bosun/term"
require_relative "bosun/workspace"
require_relative "bosun/state"
require_relative "bosun/exec"
require_relative "bosun/tool"
require_relative "bosun/guardrails"
require_relative "bosun/context"
require_relative "bosun/settings"
require_relative "bosun/agent"
require_relative "bosun/coding"
require_relative "bosun/tasks"
require_relative "bosun/skills"
require_relative "bosun/phases"
require_relative "bosun/session"
require_relative "bosun/commands"
require_relative "bosun/guard"
require_relative "bosun/space_context"
require_relative "bosun/ask"
require_relative "bosun/coordinator"
require_relative "bosun/prompt"
require_relative "bosun/headless"
require_relative "bosun/repl"
require_relative "bosun/cli"
