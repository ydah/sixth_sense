# frozen_string_literal: true

require "set"

require_relative "source_location"

module SixthSense
  module Model
    TestFile = Struct.new(
      :path,
      :framework,
      :test_cases,
      :sut_candidates,
      :metadata,
      keyword_init: true
    ) do
      def assertions
        test_cases.flat_map(&:assertions)
      end

      def executable_loc
        test_cases.sum(&:executable_loc)
      end

      def to_h
        {
          path: path,
          framework: framework,
          test_cases: test_cases.map(&:to_h),
          sut_candidates: sut_candidates.map(&:to_h),
          metadata: metadata || {}
        }
      end
    end

    TestCase = Struct.new(
      :id,
      :description,
      :location,
      :assertions,
      :ast,
      :body,
      :metadata,
      keyword_init: true
    ) do
      def executable_loc
        body.to_s.lines.count { |line| line.match?(/\S/) }
      end

      def to_h
        {
          id: id,
          description: description,
          location: location&.to_h,
          assertions: assertions.map(&:to_h),
          metadata: metadata
        }
      end
    end

    Assertion = Struct.new(
      :location,
      :matcher,
      :subject_expr,
      :message,
      keyword_init: true
    ) do
      def signature
        [matcher.to_s, subject_expr.to_s.gsub(/\s+/, " ").strip].join(":")
      end

      def to_h
        {
          location: location&.to_h,
          matcher: matcher,
          subject_expr: subject_expr,
          message: message
        }
      end
    end

    CodeUnit = Struct.new(:path, :constants, :methods, keyword_init: true) do
      def to_h
        {
          path: path,
          constants: constants,
          methods: methods
        }
      end
    end

    CoverageMap = Struct.new(
      :per_test_lines,
      :per_test_branches,
      :total_lines,
      :total_branches,
      keyword_init: true
    ) do
      # Paper basis: Zhu/Hall/May 1997 (doi:10.1145/267580.267590)
      # treats executed lines as coverage requirements for adequacy criteria.
      def line_requirements_for(test_case_id)
        normalize_requirements(per_test_lines.fetch(test_case_id, {}))
      end

      # Paper basis: Zhu/Hall/May 1997; branch requirements provide a stronger
      # structural adequacy signal than line requirements when available.
      def branch_requirements_for(test_case_id)
        normalize_requirements(per_test_branches.fetch(test_case_id, {}))
      end

      # Paper basis: Zhu/Hall/May 1997; this is the raw satisfied-line
      # requirement ratio used by adequacy/coverage.
      def line_coverage_ratio
        ratio_for(per_test_lines, total_lines)
      end

      # Paper basis: Zhu/Hall/May 1997; this is the raw satisfied-branch
      # requirement ratio preferred by adequacy/coverage.
      def branch_coverage_ratio
        ratio_for(per_test_branches, total_branches)
      end

      private

      def ratio_for(data, totals)
        covered_requirements = data.values.flat_map do |requirements_by_path|
          normalize_requirements(requirements_by_path).to_a
        end.to_set
        covered = covered_requirements.length
        total = totals ? normalize_requirements(totals).length : covered
        return nil if total.zero?

        covered.to_f / total
      end

      def normalize_requirements(requirements_by_path)
        requirements_by_path.flat_map do |path, requirements|
          requirements.map { |requirement| [path, requirement] }
        end.to_set
      end
    end

    CheckedCoverageMap = Struct.new(:per_test_checked_lines, :executed_lines, keyword_init: true) do
      # Paper basis: Schuler/Zeller 2011 (doi:10.1109/ICST.2011.32)
      # scores the fraction of executed code that is checked by an oracle.
      def checked_ratio
        executed = normalize_requirements(executed_lines || {})
        return nil if executed.empty?

        checked = per_test_checked_lines.values.flat_map do |requirements_by_path|
          normalize_requirements(requirements_by_path).to_a
        end.to_set
        (checked & executed).length.to_f / executed.length
      end

      # Paper basis: Schuler/Zeller 2011; unchecked executed lines are reported
      # as oracle-quality gaps rather than ordinary coverage gaps.
      def unchecked_lines
        checked = per_test_checked_lines.values.flat_map do |requirements_by_path|
          normalize_requirements(requirements_by_path).to_a
        end.to_set
        normalize_requirements(executed_lines || {}) - checked
      end

      private

      def normalize_requirements(requirements_by_path)
        requirements_by_path.flat_map do |path, requirements|
          requirements.map { |requirement| [path, requirement] }
        end.to_set
      end
    end

    Mutant = Struct.new(
      :id,
      :operator,
      :location,
      :status,
      :diff,
      :killing_hint,
      :metadata,
      keyword_init: true
    ) do
      # Paper basis: Jia/Harman 2011 (doi:10.1109/TSE.2010.62) counts killed
      # mutants as behaviorally distinguished by the test suite.
      def killed?
        return timeout_killed? if status == :timeout || status == "timeout"

        status == :killed || status == "killed" || status == :timeout
      end

      # Paper basis: Jia/Harman 2011 describes equivalent mutants as a threat;
      # equivalent/skipped mutants are excluded from the mutation-score denominator.
      def excluded?
        status == :excluded || status == "excluded" || status == :equivalent || status == :skipped || status == "skipped"
      end

      def to_h
        {
          id: id,
          operator: operator,
          location: location&.to_h,
          status: status,
          diff: diff,
          killing_hint: killing_hint,
          metadata: metadata || {}
        }
      end

      private

      def timeout_killed?
        (metadata || {}).fetch("timeout_policy", "killed") == "killed"
      end
    end

    KillMatrix = Struct.new(:mutants, :kills, :metadata, keyword_init: true) do
      # Paper basis: Jia/Harman 2011 defines mutation score as killed mutants
      # over non-excluded mutants; Just et al. 2014 validates its fault relation.
      def mutation_score
        override = (metadata || {}).dig("summary", "mutation_score")
        return override.to_f if override

        countable = mutants.reject(&:excluded?)
        return nil if countable.empty?

        countable.count(&:killed?).to_f / countable.length
      end

      def matrix?
        (metadata || {}).fetch("mode", "matrix") == "matrix"
      end

      def surviving_mutants
        mutants.reject(&:excluded?).reject(&:killed?)
      end

      def timeout_ratio
        countable = mutants.reject(&:excluded?)
        return 0.0 if countable.empty?

        countable.count { |mutant| mutant.status == :timeout || mutant.status == "timeout" }.to_f / countable.length
      end

      def sampled?
        !!(metadata || {}).dig("sampling", "sampled")
      end

      # Paper basis: Jia/Harman 2011 highlights equivalent mutants; the ratio is
      # surfaced to warn about excessive denominator exclusions.
      def equivalent_ratio
        return 0.0 if mutants.empty?

        mutants.count { |mutant| mutant.status == :equivalent || mutant.status == "equivalent" }.to_f / mutants.length
      end

      # Paper basis: Koochakzadeh/Garousi 2010 uses killed-mutant sets as
      # requirements for mutation-based redundancy detection.
      def kill_requirements_for(test_case_id)
        kills.fetch(test_case_id, Set.new).to_set
      end
    end
  end
end
