# frozen_string_literal: true

module SixthSense
  module Result
    Reference = Struct.new(:authors, :title, :venue, :year, :doi, keyword_init: true) do
      def to_h
        {
          authors: authors,
          title: title,
          venue: venue,
          year: year,
          doi: doi
        }
      end
    end

    Finding = Struct.new(
      :analyzer_id,
      :rule_id,
      :severity,
      :location,
      :message,
      :references,
      :suggestion,
      keyword_init: true
    ) do
      def to_h
        {
          analyzer_id: analyzer_id,
          rule_id: rule_id,
          severity: severity,
          location: location&.to_h,
          message: message,
          references: references.map(&:to_h),
          suggestion: suggestion
        }
      end
    end

    AxisScore = Struct.new(
      :axis,
      :value,
      :confidence,
      :findings,
      :measured,
      keyword_init: true
    ) do
      def measured?
        measured != false && !value.nil?
      end

      def to_h
        {
          axis: axis,
          value: value,
          confidence: confidence,
          measured: measured?,
          findings: findings.map(&:to_h)
        }
      end
    end

    FileReport = Struct.new(
      :test_file,
      :axis_scores,
      :composite,
      :level,
      :warnings,
      keyword_init: true
    ) do
      def findings
        axis_scores.flat_map(&:findings)
      end

      def to_h
        {
          test_file: test_file.to_h,
          axis_scores: axis_scores.to_h { |score| [score.axis, score.to_h] },
          composite: composite,
          level: level,
          warnings: warnings
        }
      end
    end
  end
end
