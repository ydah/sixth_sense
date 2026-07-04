# frozen_string_literal: true

require_relative "../result"

module SixthSense
  module Scoring
    class Aggregator
      AXES = %i[adequacy redundancy quality].freeze

      def initialize(level:)
        @level = level
      end

      def analyze(test_file, context)
        analyzer_results = applicable_analyzers.map { |analyzer_class| analyzer_class.new.analyze(test_file, context) }
        axis_scores = AXES.map { |axis| axis_score(axis, analyzer_results) }
        measured_values = axis_scores.select(&:measured?).map(&:value)

        Result::FileReport.new(
          test_file: test_file,
          axis_scores: axis_scores,
          composite: measured_values.empty? ? nil : measured_values.min.round(2),
          level: @level,
          warnings: context.warnings
        )
      end

      private

      def applicable_analyzers
        SixthSense.analyzers.select do |analyzer_class|
          analyzer_class.level && analyzer_class.level <= @level
        end
      end

      def axis_score(axis, analyzer_results)
        results = analyzer_results.select { |item| item.axis == axis }
        findings = results.flat_map(&:findings)
        measured = results.select(&:measured?)

        case axis
        when :adequacy
          adequacy_score(measured, findings)
        when :redundancy
          prioritized_score(axis, measured, findings, %w[redundancy/mutation_based redundancy/coverage_based redundancy/clone])
        when :quality
          minimum_score(axis, measured, findings)
        else
          unmeasured_axis(axis, findings)
        end
      end

      # Paper basis: Just et al. 2014 and Papadakis et al. 2018 motivate the
      # mutation-heavy weighting; Inozemtseva/Holmes 2014 and Schuler/Zeller
      # 2011 keep coverage and checked coverage as lower-weight signals.
      def adequacy_score(results, findings)
        mutation = results.find { |item| item.analyzer_id == "adequacy/mutation" }
        coverage = results.find { |item| item.analyzer_id == "adequacy/coverage" }
        checked = results.find { |item| item.analyzer_id == "adequacy/checked_coverage" }
        weighted = []
        weighted << [mutation.score, 0.60] if mutation
        weighted << [coverage.score, 0.25] if coverage
        weighted << [checked.score, 0.15] if checked
        return unmeasured_axis(:adequacy, findings) if weighted.empty?

        total_weight = weighted.sum(&:last)
        value = weighted.sum { |score, weight| score * (weight / total_weight) }
        confidence = mutation ? :high : :medium
        Result::AxisScore.new(
          axis: :adequacy,
          value: value.round(2),
          confidence: confidence,
          findings: findings,
          measured: true
        )
      end

      # Paper basis: Koochakzadeh/Garousi 2010 makes mutation requirements the
      # more precise redundancy signal, with coverage minimization as fallback.
      def prioritized_score(axis, results, findings, analyzer_ids)
        selected = analyzer_ids.filter_map { |id| results.find { |item| item.analyzer_id == id } }.first
        return unmeasured_axis(axis, findings) unless selected

        Result::AxisScore.new(
          axis: axis,
          value: selected.score.round(2),
          confidence: selected.confidence,
          findings: selected.findings,
          measured: true
        )
      end

      def minimum_score(axis, results, findings)
        return unmeasured_axis(axis, findings) if results.empty?

        selected = results.min_by(&:score)
        Result::AxisScore.new(
          axis: axis,
          value: selected.score.round(2),
          confidence: selected.confidence,
          findings: findings,
          measured: true
        )
      end

      def unmeasured_axis(axis, findings)
        Result::AxisScore.new(
          axis: axis,
          value: nil,
          confidence: :low,
          findings: findings,
          measured: false
        )
      end
    end
  end
end
