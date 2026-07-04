# frozen_string_literal: true

module SixthSense
  module Runners
    module CoverageSnapshot
      module_function

      def snapshot_for(result)
        lines = {}
        executable_lines = {}
        branches = {}
        executable_branches = {}
        result.each do |path, payload|
          line_counts = payload.is_a?(Hash) ? payload[:lines] || payload["lines"] : payload
          branch_counts = payload[:branches] || payload["branches"] if payload.is_a?(Hash)
          lines[path] = covered_lines(line_counts)
          executable_lines[path] = executable_lines(line_counts)
          branches[path] = covered_branches(branch_counts)
          executable_branches[path] = executable_branches(branch_counts)
        end
        {
          "lines" => lines,
          "executable_lines" => executable_lines,
          "branches" => branches,
          "executable_branches" => executable_branches
        }
      end

      def covered_lines(line_counts)
        Array(line_counts).each_with_index.filter_map { |count, index| index + 1 if count.to_i.positive? }
      end

      def executable_lines(line_counts)
        Array(line_counts).each_with_index.filter_map { |count, index| index + 1 unless count.nil? }
      end

      def covered_branches(branches)
        return [] unless branches.respond_to?(:each)

        branches.each_with_index.filter_map do |branch, index|
          "#{branch_key(branch)}:#{index}" if branch_executed?(branch)
        end
      end

      def executable_branches(branches)
        return [] unless branches.respond_to?(:each)

        branches.each_with_index.map { |branch, index| "#{branch_key(branch)}:#{index}" }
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
