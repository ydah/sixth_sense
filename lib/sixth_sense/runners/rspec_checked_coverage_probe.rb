# frozen_string_literal: true

require "stringio"

require_relative "checked_coverage_trace"

module SixthSense
  module Runners
    class RSpecCheckedCoverageProbe
      class << self
        def run(spec_path, line)
          require "rspec/core"
          require "rspec/expectations"

          status = CheckedCoverageTrace.capture do
            RSpec::Core::Runner.run(["--options", File::NULL, "#{spec_path}:#{line}"], StringIO.new, StringIO.new)
          end
          exit(status)
        rescue LoadError => error
          warn error.message
          exit(127)
        end
      end
    end
  end
end
