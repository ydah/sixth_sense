# frozen_string_literal: true

require "coverage"
require "json"
require "stringio"

module SixthSense
  module Runners
    class RSpecCoverageProbe
      class << self
        def run(spec_path, line)
          require "rspec/core"
          require "rspec/expectations"

          Coverage.start(lines: true, branches: true)
          status = RSpec::Core::Runner.run(["--options", File::NULL, "#{spec_path}:#{line}"], StringIO.new, StringIO.new)
          result = Coverage.result
          write_snapshot(result)
          exit(status)
        rescue LoadError => error
          warn error.message
          exit(127)
        end

        private

        def write_snapshot(result)
          output = ENV.fetch("SIXTH_SENSE_COVERAGE_OUTPUT")
          File.write(output, JSON.generate(snapshot_for(result)))
        end

        def snapshot_for(result)
          lines = {}
          executable_lines = {}
          branches = {}
          executable_branches = {}
          result.each do |path, payload|
            if payload.is_a?(Hash)
              lines[path] = covered_lines(payload[:lines] || payload["lines"])
              executable_lines[path] = executable_lines(payload[:lines] || payload["lines"])
              branches[path] = covered_branches(payload[:branches] || payload["branches"])
              executable_branches[path] = executable_branches(payload[:branches] || payload["branches"])
            else
              lines[path] = covered_lines(payload)
              executable_lines[path] = executable_lines(payload)
            end
          end
          {
            lines: lines,
            executable_lines: executable_lines,
            branches: branches,
            executable_branches: executable_branches
          }
        end

        def covered_lines(line_counts)
          Array(line_counts).each_with_index.filter_map do |count, index|
            index + 1 if count.to_i.positive?
          end
        end

        def executable_lines(line_counts)
          Array(line_counts).each_with_index.filter_map do |count, index|
            index + 1 unless count.nil?
          end
        end

        def covered_branches(branches)
          return [] unless branches.respond_to?(:each)

          branches.each_with_index.filter_map do |branch, index|
            "#{branch_key(branch)}:#{index}" if branch_executed?(branch)
          end
        end

        def executable_branches(branches)
          return [] unless branches.respond_to?(:each)

          branches.each_with_index.map do |branch, index|
            "#{branch_key(branch)}:#{index}"
          end
        end

        def branch_key(branch)
          branch.respond_to?(:first) ? branch.first.inspect : branch.inspect
        end

        def branch_executed?(branch)
          values = branch.respond_to?(:last) ? branch.last : branch
          return values.to_i.positive? if values.is_a?(Integer)
          return values.values.any? { |count| count.to_i.positive? } if values.respond_to?(:values)

          false
        end
      end
    end
  end
end
