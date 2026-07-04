# frozen_string_literal: true

require_relative "../analyzer"

module SixthSense
  module Analyzers
    class AdequacyMutation < Analyzer
      analyzer_id "adequacy/mutation"
      axis :adequacy
      level 2

      reference authors: "Jia, Y.; Harman, M.",
                title: "An Analysis and Survey of the Development of Mutation Testing",
                venue: "IEEE Transactions on Software Engineering",
                year: 2011,
                doi: "10.1109/TSE.2010.62"
      reference authors: "Just, R. et al.",
                title: "Are Mutants a Valid Substitute for Real Faults in Software Testing?",
                venue: "FSE",
                year: 2014,
                doi: "10.1145/2635868.2635929"

      # Paper basis: Jia/Harman 2011 (doi:10.1109/TSE.2010.62) defines
      # mutation score; Just et al. 2014 (doi:10.1145/2635868.2635929)
      # supports mutants as a proxy for real fault detection.
      def analyze(test_file, context)
        matrix = context.kill_matrix_for(test_file)
        return no_subjects(test_file) if !matrix && test_file.sut_candidates.empty?
        if matrix && !matrix.mutation_score
          return result(score: nil, measured: false, confidence: :low, findings: operational_findings(matrix, context))
        end
        return unmeasured(confidence: :low) unless matrix&.mutation_score

        findings = operational_findings(matrix, context)
        findings.concat(matrix.surviving_mutants.map do |mutant|
          finding(
            rule_id: mutant.status.to_s == "timeout" ? "mutation_timeout" : "surviving_mutant",
            severity: :warning,
            location: mutant.location,
            message: mutant_message(mutant),
            suggestion: mutant_suggestion(mutant)
          )
        end)

        result(score: (matrix.mutation_score * 100.0).round(2), findings: findings, confidence: confidence_for(matrix))
      end

      private

      def no_subjects(test_file)
        result(
          score: nil,
          measured: false,
          confidence: :low,
          findings: [
            finding(
              rule_id: "no_subjects",
              severity: :warning,
              location: test_file.test_cases.first&.location,
              message: "No mutation subjects were inferred for this test file.",
              suggestion: "Add an explicit mapping entry with mutation subjects or SUT paths."
            )
          ]
        )
      end

      # Paper basis: Jia/Harman 2011 discusses equivalent mutants and
      # operational mutation-analysis threats such as timeouts/sampling.
      def operational_findings(matrix, context)
        findings = warning_findings(matrix)
        if matrix.sampled?
          findings << finding(
            rule_id: "sampled_mutants",
            severity: :info,
            location: nil,
            message: "Mutation analysis used a deterministic sample because generated mutants exceeded the configured limit.",
            suggestion: "Increase mutation.max_mutants or run a narrower target for full precision."
          )
        end
        if matrix.timeout_ratio > 0.2
          findings << finding(
            rule_id: "timeout_rate_high",
            severity: :warning,
            location: nil,
            message: "More than 20% of counted mutants timed out.",
            suggestion: "Increase mutation.timeout or inspect timeout-prone code before trusting the score."
          )
        end
        threshold = context.config_fetch(:mutation, :equivalent_threshold, default: 0.2).to_f
        if matrix.equivalent_ratio > threshold
          findings << finding(
            rule_id: "equivalent_rate_high",
            severity: :warning,
            location: nil,
            message: "Equivalent mutant annotations exceed the configured threshold.",
            suggestion: "Review equivalent annotations to avoid hiding real surviving mutants."
          )
        end
        findings
      end

      def warning_findings(matrix)
        Array((matrix.metadata || {})["warnings"]).map do |warning|
          type = warning.is_a?(Hash) ? warning.fetch("type", "mutation_warning") : "mutation_warning"
          message = warning.is_a?(Hash) ? warning.fetch("message", warning.inspect) : warning.to_s
          finding(
            rule_id: type,
            severity: :warning,
            location: nil,
            message: message,
            suggestion: suggestion_for_warning(type)
          )
        end
      end

      def suggestion_for_warning(type)
        return "Fix or quarantine the failing baseline test before trusting mutation results." if type.to_s == "unstable_baseline"

        "Review mutation execution settings."
      end

      def confidence_for(matrix)
        return :medium if matrix.sampled? || matrix.timeout_ratio > 0.2

        :high
      end

      def mutant_message(mutant)
        return "Mutant #{mutant.id} timed out." if mutant.status.to_s == "timeout"

        "Mutant #{mutant.id} survived."
      end

      def mutant_suggestion(mutant)
        return "Increase timeout or add a faster assertion that distinguishes this mutation." if mutant.status.to_s == "timeout"

        mutant.killing_hint || "Add an expectation that distinguishes this mutation."
      end
    end
  end
end
