# frozen_string_literal: true

require "rake"

require_relative "cli"

module SixthSense
  class RakeTask
    def initialize(name = :sixth_sense)
      desc "Run SixthSense guardrails"
      task name do
        exit CLI.new.run(["guard"])
      end
    end
  end
end
