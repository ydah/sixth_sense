# frozen_string_literal: true

require "set"

require_relative "../model"

module SixthSense
  module Runners
    class CheckedCoverageEstimator
      def estimate(test_file, coverage_map)
        checked = {}
        executed = Hash.new { |hash, key| hash[key] = Set.new }

        test_file.test_cases.each do |test_case|
          covered_by_path = group_requirements(coverage_map.line_requirements_for(test_case.id))
          sut_paths = test_file.sut_candidates.map { |unit| File.expand_path(unit.path) }.to_set
          covered_by_path.each do |path, lines|
            executed[path].merge(lines) if sut_paths.include?(File.expand_path(path))
          end
          checked[test_case.id] = checked_lines_for(test_file, test_case, covered_by_path)
        end

        Model::CheckedCoverageMap.new(
          per_test_checked_lines: checked,
          executed_lines: executed.transform_values(&:to_a)
        )
      end

      private

      def checked_lines_for(test_file, test_case, covered_by_path)
        tokens = assertion_tokens(test_case)
        return {} if tokens.empty?

        test_file.sut_candidates.each_with_object({}) do |unit, checked|
          covered_path = covered_by_path.keys.find { |path| File.expand_path(path) == File.expand_path(unit.path) }
          next unless covered_path
          next unless token_matches_unit?(tokens, unit)

          checked[covered_path] = covered_by_path.fetch(covered_path).to_a
        end
      end

      def group_requirements(requirements)
        requirements.each_with_object(Hash.new { |hash, key| hash[key] = Set.new }) do |(path, line), grouped|
          grouped[path] << line
        end
      end

      def assertion_tokens(test_case)
        test_case.assertions.flat_map do |assertion|
          assertion.subject_expr.to_s.scan(/[A-Za-z_]\w*[!?=]?/)
        end.to_set
      end

      def token_matches_unit?(tokens, unit)
        unit.constants.any? { |constant| tokens.include?(constant.split("::").last) } ||
          unit.methods.any? { |method_name| tokens.include?(method_name.delete_suffix("=")) || tokens.include?(method_name) }
      end
    end
  end
end
