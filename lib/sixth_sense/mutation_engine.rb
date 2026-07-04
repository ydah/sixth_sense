# frozen_string_literal: true

module SixthSense
  Availability = Struct.new(:available, :reason, keyword_init: true) do
    def available?
      available
    end
  end

  MutationPlan = Struct.new(:engine, :mode, :subjects, :test_files, :source_units, keyword_init: true) do
    def to_h
      {
        engine: engine,
        mode: mode,
        subjects: subjects,
        test_files: test_files,
        source_units: source_units
      }
    end
  end

  MutationRunResult = Struct.new(:plan, :command, :success, :stdout, :stderr, :status, keyword_init: true) do
    def success?
      success
    end

    def to_h
      {
        plan: plan.to_h,
        command: command,
        success: success,
        stdout: stdout,
        stderr: stderr,
        status: status
      }
    end
  end

  class MutationEngine
    def plan(sut_units:, test_files:)
      raise NotImplementedError
    end

    def run(_plan, cache:)
      raise NotImplementedError
    end

    def availability
      raise NotImplementedError
    end
  end
end
