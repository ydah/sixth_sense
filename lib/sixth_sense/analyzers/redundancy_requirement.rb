# frozen_string_literal: true

require "set"

require_relative "../analyzer"

module SixthSense
  module Analyzers
    module RedundancyRequirement
      private

      # Paper basis: Harrold/Gupta/Soffa 1993 reduces suite size by retaining
      # representatives that cover requirements; Rothermel et al. 1998 motivates
      # preserving oracle-distinct tests instead of blindly deleting them.
      def analyze_requirements(test_file, requirements_by_id, confidence:)
        return result(score: 100.0, findings: [], confidence: confidence) if test_file.test_cases.empty?

        selected_ids = greedy_representatives(test_file, requirements_by_id)
        redundant = test_file.test_cases.reject { |test_case| selected_ids.include?(test_case.id) }
        penalties = redundant.to_h do |test_case|
          [test_case, oracle_penalty(test_case, test_file, selected_ids)]
        end
        score = 100.0 * (1.0 - penalties.values.sum / [test_file.test_cases.length, 1].max)
        findings = penalties.map do |test_case, penalty|
          finding(
            rule_id: "redundant_candidate",
            severity: :warning,
            location: test_case.location,
            message: "Example is covered by the representative requirement set.",
            suggestion: penalty >= 1.0 ? "Review for consolidation." : "Coverage overlaps, but assertions differ; review manually."
          )
        end

        result(score: [[score, 0.0].max, 100.0].min.round(2), findings: findings, confidence: confidence)
      end

      # Paper basis: Harrold/Gupta/Soffa 1993; greedy set-cover approximation
      # selects tests that cover the most still-uncovered requirements.
      def greedy_representatives(test_file, requirements_by_id)
        uncovered = requirements_by_id.values.reduce(Set.new, :|)
        selected = Set.new

        until uncovered.empty?
          candidate = test_file.test_cases.max_by do |test_case|
            new_coverage = requirements_by_id.fetch(test_case.id, Set.new) & uncovered
            [new_coverage.length, test_case.assertions.length, -(test_case.location&.line || 0)]
          end
          break unless candidate

          covered_now = requirements_by_id.fetch(candidate.id, Set.new) & uncovered
          break if covered_now.empty?

          selected << candidate.id
          uncovered -= covered_now
        end

        selected
      end

      # Paper basis: Rothermel et al. 1998; overlap is penalized less when the
      # assertion/oracle signature differs, preserving possible fault detection.
      def oracle_penalty(test_case, test_file, selected_ids)
        signature_set = test_case.assertions.map(&:signature).to_set
        selected_signature_sets = test_file.test_cases.select { |item| selected_ids.include?(item.id) }
                                         .map { |item| item.assertions.map(&:signature).to_set }
        selected_signature_sets.include?(signature_set) ? 1.0 : 0.5
      end
    end
  end
end
