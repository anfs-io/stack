# frozen_string_literal: true

require_relative "tool"
require_relative "term"

module Bosun
  # Phases: the lead agent hands a self-contained piece of work to a fresh subagent with its own
  # context and budget, and gets back only the subagent's final report.
  module Phases
    extend ToolFactory
    extend Term

    # Added to the lead's system prompt.
    LEAD_PROMPT = "For tasks that need more than about 10 steps, break the work into phases and run " \
                  "each with run_phase. Pass each phase short notes: what earlier phases found or " \
                  "changed that this one needs. Do small tasks yourself."

    # Added to every subagent's system prompt.
    PHASE_PROMPT = "You are running one phase of a larger task, in a fresh context. Do only this " \
                   "phase's goal. Finish with a short report: what you did, files changed, and " \
                   "anything the next phase needs to know."

    module_function

    # +spawn+ returns a fresh Agent for one phase. +on_done+ gets the phase's Budget, so the
    # lead can count its tokens toward the turn.
    def build_tool(on_done: nil, &spawn)
      tool(
        name: "run_phase",
        description: "Run one phase of a larger task in a fresh subagent with its own context and " \
                     "budget. It has the same tools (but can't start phases) and " \
                     "returns its final report.",
        schema: {
          type: "object",
          properties: {
            goal: {type: "string", description: "What this phase must achieve, self-contained"},
            notes: {type: "string", description: "Short notes from earlier phases that this one needs"}
          },
          required: ["goal"]
        }
      ) { |input| run(spawn.call, input.fetch(:goal), input[:notes], on_done) }
    end

    def run(agent, goal, notes, on_done = nil)
      puts "#{Term::CYAN}┌ phase: #{goal}#{Term::RESET}"
      prompt = "Goal: #{goal}"
      prompt += "\n\nNotes from earlier phases:\n#{notes}" unless notes.to_s.strip.empty?
      messages = [{role: "user", content: prompt}]
      begin
        budget = agent.run(messages)
      ensure
        on_done&.call(agent.budget) if agent.budget # count its tokens even if it failed
      end
      puts "#{Term::CYAN}└ phase done · #{budget}#{Term::RESET}"

      report = messages.reverse_each.find { |m| m[:role] == "assistant" }
      text = Array(report && report[:content]).select { |b| b.type == :text }.map(&:text).join("\n").strip
      text = "(The phase ended without a report.)" if text.empty?
      # A budget stop leaves the history ending in "not run" tool results, not an assistant reply.
      stopped = messages.last[:role] == "user"
      stopped ? "#{text}\n\n[Phase stopped early: #{budget.exhausted}. Its work may be incomplete.]" : text
    end
  end
end
