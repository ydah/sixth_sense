# frozen_string_literal: true

require_relative "../analyzer"

module SixthSense
  module Analyzers
    class QualityTestSmells < Analyzer
      analyzer_id "quality/test_smells"
      axis :quality
      level 0

      reference authors: "van Deursen, A.; Moonen, L.; van den Bergh, A.; Kok, G.",
                title: "Refactoring Test Code",
                venue: "XP",
                year: 2001
      reference authors: "Meszaros, G.",
                title: "xUnit Test Patterns: Refactoring Test Code",
                venue: "Addison-Wesley",
                year: 2007
      reference authors: "Peruma, A. et al.",
                title: "tsDetect: An Open Source Test Smells Detection Tool",
                venue: "ESEC/FSE",
                year: 2020,
                doi: "10.1145/3368089.3417921"
      reference authors: "Luo, Q.; Hariri, F.; Eloussi, L.; Marinov, D.",
                title: "An Empirical Analysis of Flaky Tests",
                venue: "FSE",
                year: 2014,
                doi: "10.1145/2635868.2635920"

      WEIGHTS = {
        assertion_roulette: 3,
        eager_test: 3,
        mystery_guest: 3,
        sleepy_test: 3,
        general_fixture: 2,
        conditional_logic: 2,
        sensitive_equality: 2,
        empty_or_pending: 2,
        duplicate_assert: 1,
        magic_number: 1
      }.freeze

      # Paper/book basis: van Deursen et al. 2001, Meszaros 2007, and
      # tsDetect/Peruma et al. 2020 (doi:10.1145/3368089.3417921)
      # define the test-smell families aggregated here.
      def analyze(test_file, context)
        findings = test_file.test_cases.flat_map { |test_case| findings_for(test_case, context) }
        findings.reject! { |finding| disabled?(test_file, finding) }
        score = quality_score(test_file, findings, context)

        result(score: score, findings: findings, confidence: :high)
      end

      private

      def findings_for(test_case, context)
        [
          assertion_roulette(test_case, context),
          eager_test(test_case),
          mystery_guest(test_case),
          sensitive_equality(test_case),
          conditional_logic(test_case),
          sleepy_test(test_case),
          empty_or_pending(test_case),
          general_fixture(test_case),
          duplicate_assert(test_case),
          magic_number(test_case)
        ].flatten.compact
      end

      # Reference basis: van Deursen et al. 2001 and Meszaros 2007 describe
      # assertion roulette as multiple unlabeled assertions obscuring failures.
      def assertion_roulette(test_case, context)
        threshold = context.config_fetch(:quality, :assertion_roulette_threshold, default: 3)
        threshold += 2 if test_case.metadata[:aggregate_failures] || test_case.body.include?("aggregate_failures")
        unlabelled = test_case.assertions.count { |assertion| assertion.message.to_s.empty? }
        return if unlabelled < threshold

        finding(
          rule_id: "assertion_roulette",
          severity: :warning,
          location: test_case.location,
          message: "#{unlabelled} expectations share one example without explanatory messages.",
          suggestion: "Split the example or add expectation messages so failures identify intent."
        )
      end

      # Reference basis: van Deursen et al. 2001 and tsDetect/Peruma et al. 2020
      # identify eager tests as examples exercising too many production methods.
      def eager_test(test_case)
        method_calls = test_case.body.scan(/\b([a-z_]\w*)\.([a-z_]\w*[!?=]?)\b/).filter_map do |receiver, method_name|
          next if %w[expect is_expected to not_to to_not should should_not].include?(receiver)
          next if %w[to not_to to_not should should_not eq eql equal include match be].include?(method_name)

          "#{receiver}.#{method_name}"
        end.uniq
        return if method_calls.length < 3

        finding(
          rule_id: "eager_test",
          severity: :warning,
          location: test_case.location,
          message: "Example exercises #{method_calls.length} distinct public calls.",
          suggestion: "Keep one behavioral reason to fail per example where practical."
        )
      end

      # Reference basis: van Deursen et al. 2001 and Meszaros 2007 define
      # mystery guests as hidden external fixture/file dependencies.
      def mystery_guest(test_case)
        return unless test_case.body.match?(/\b(File\.read|YAML\.load_file|fixture_file|fixtures\/|fixtures_path)\b/)

        finding(
          rule_id: "mystery_guest",
          severity: :warning,
          location: test_case.location,
          message: "Example depends directly on external fixture or file content.",
          suggestion: "Route fixture setup through named factories or helpers."
        )
      end

      # Reference basis: tsDetect/Peruma et al. 2020 includes fragile equality
      # checks over stringified representations among test-smell detectors.
      def sensitive_equality(test_case)
        return unless test_case.body.match?(/(to_s|inspect)\)?\.to\s+(eq|eql|match)|expect\([^)]*\.(to_s|inspect)\)/)

        finding(
          rule_id: "sensitive_equality",
          severity: :warning,
          location: test_case.location,
          message: "Example compares stringified object representation.",
          suggestion: "Assert on stable domain attributes instead of formatting."
        )
      end

      # Reference basis: Meszaros 2007 and tsDetect/Peruma et al. 2020 treat
      # control flow in tests as a maintainability smell.
      def conditional_logic(test_case)
        return unless test_case.body.match?(/\b(if|case|unless|while|until|for)\b|\.each\s+do\b/)

        finding(
          rule_id: "conditional_logic",
          severity: :warning,
          location: test_case.location,
          message: "Example contains control flow.",
          suggestion: "Move branching setup into separate examples or helpers."
        )
      end

      # Paper basis: Luo et al. 2014 (doi:10.1145/2635868.2635920) reports
      # timing and asynchronous waits as common flaky-test triggers.
      def sleepy_test(test_case)
        return unless test_case.body.match?(/\bsleep(?:\s|\()|\bTime\.now\b|\bDate\.today\b/)

        finding(
          rule_id: "sleepy_test",
          severity: :warning,
          location: test_case.location,
          message: "Example uses sleep or wall-clock time directly.",
          suggestion: "Use deterministic waiting or time-freezing support."
        )
      end

      # Reference basis: van Deursen et al. 2001 and Meszaros 2007 describe
      # general fixtures as broad setup not used by each individual test.
      def general_fixture(test_case)
        fixtures = Array(test_case.metadata[:fixtures])
        return if fixtures.empty?

        unused = fixtures.filter_map do |fixture|
          names = [fixture[:name], *fixture[:ivars]].compact.reject(&:empty?)
          next if names.empty?
          next if names.any? { |name| test_case.body.include?(name.to_s) }

          fixture
        end
        return if unused.empty?

        finding(
          rule_id: "general_fixture",
          severity: :warning,
          location: test_case.location,
          message: "Example does not use #{unused.length} fixture setup item(s).",
          suggestion: "Move unused setup into examples that need it or narrower contexts."
        )
      end

      # Reference basis: tsDetect/Peruma et al. 2020 includes empty and skipped
      # tests among executable-test quality smells.
      def empty_or_pending(test_case)
        return unless test_case.metadata[:pending] || test_case.body.strip.empty? || test_case.body.match?(/\b(pending|skip)\b/)

        finding(
          rule_id: "empty_or_pending",
          severity: :warning,
          location: test_case.location,
          message: "Example is empty, pending, or skipped.",
          suggestion: "Remove it or turn it into an executable expectation."
        )
      end

      # Reference basis: tsDetect/Peruma et al. 2020 motivates duplicate
      # assertion detection as a low-severity maintainability smell.
      def duplicate_assert(test_case)
        duplicates = test_case.assertions.group_by(&:signature).select { |_signature, assertions| assertions.length > 1 }
        return if duplicates.empty?

        finding(
          rule_id: "duplicate_assert",
          severity: :info,
          location: test_case.location,
          message: "Example repeats #{duplicates.length} assertion signature(s).",
          suggestion: "Delete duplicate expectations unless repetition documents separate behavior."
        )
      end

      # Reference basis: Meszaros 2007 and tsDetect/Peruma et al. 2020 treat
      # unexplained expected literals as a context-dependent test smell.
      def magic_number(test_case)
        literal_expectations = test_case.body.scan(/\b(?:eq|eql|be|be_within)\(?\s*(-?\d+(?:\.\d+)?)\b/)
        return if literal_expectations.length < 3

        finding(
          rule_id: "magic_number",
          severity: :info,
          location: test_case.location,
          message: "Example uses #{literal_expectations.length} numeric expected values.",
          suggestion: "Name important constants or derive expected values from domain terms."
        )
      end

      # Paper basis: Bavota et al. 2015 (doi:10.1007/s10664-014-9313-0) and
      # Spadini et al. 2018 (doi:10.1109/ICSME.2018.00010) motivate weighted
      # smell impact; this score keeps those weights tiered rather than learned.
      def quality_score(test_file, findings, context)
        cap = context.config_fetch(:quality, :smell_cap, default: 5)
        penalty = findings.group_by { |item| item.rule_id.to_sym }.sum do |rule_id, rule_findings|
          WEIGHTS.fetch(rule_id, 1) * [rule_findings.length, cap].min
        end
        loc_norm = [test_file.executable_loc / 100.0, 1.0].max
        quality_raw = 100.0 - (12.0 * penalty / loc_norm)
        [[quality_raw, 0.0].max, 100.0].min.round(2)
      end

      def disabled?(test_file, finding)
        source = File.file?(test_file.path) ? File.read(test_file.path) : ""
        directives = source.scan(/#\s*sixth_sense:disable\s+([A-Za-z0-9_\/,-]+)/).flatten.flat_map { |item| item.split(",") }
        directives.include?(finding.rule_id) || directives.include?(finding.analyzer_id) || directives.include?("all")
      end
    end
  end
end
