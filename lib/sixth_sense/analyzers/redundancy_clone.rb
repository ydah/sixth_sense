# frozen_string_literal: true

require_relative "../analyzer"

module SixthSense
  module Analyzers
    class RedundancyClone < Analyzer
      analyzer_id "redundancy/clone"
      axis :redundancy
      level 0

      reference authors: "Roy, C. K.; Cordy, J. R.",
                title: "A Survey on Software Clone Detection Research",
                venue: "Queen's University Technical Report",
                year: 2007

      # Paper basis: Roy/Cordy 2007 surveys Type-1/2 clone detection; this
      # groups normalized test bodies as a low-confidence clone signal.
      def analyze(test_file, _context)
        groups = test_file.test_cases.group_by { |test_case| normalize_body(test_case.body) }
        clone_groups = groups.reject { |normalized, cases| normalized.empty? || cases.length < 2 }
        duplicate_count = clone_groups.values.sum { |cases| cases.length - 1 }
        score = 100.0 * (1.0 - duplicate_count.to_f / [test_file.test_cases.length, 1].max)
        findings = clone_groups.values.flat_map do |cases|
          cases.drop(1).map do |test_case|
            finding(
              rule_id: "test_clone",
              severity: :info,
              location: test_case.location,
              message: "Example body is a Type-1/2 clone of another example in this file.",
              suggestion: "Extract setup or merge examples only if the behavioral intent is identical."
            )
          end
        end

        result(score: score.round(2), findings: findings, confidence: :low)
      end

      private

      # Paper basis: Roy/Cordy 2007 Type-2 clones allow renamed literals/tokens,
      # so literals are normalized before duplicate grouping.
      def normalize_body(body)
        body.to_s
            .gsub(/#.*$/, "")
            .gsub(/(["']).*?\1/, "STR")
            .gsub(/:\w+/, ":SYM")
            .gsub(/\b-?\d+(?:\.\d+)?\b/, "NUM")
            .gsub(/\s+/, " ")
            .strip
      end
    end
  end
end
