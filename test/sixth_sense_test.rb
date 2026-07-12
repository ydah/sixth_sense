# frozen_string_literal: true

require_relative "test_helper"

class SixthSenseTest < Minitest::Test
  def test_rspec_adapter_extracts_examples_assertions_and_sut
    in_fixture_project do
      adapter = SixthSense::Adapters::RSpec.new
      test_file = adapter.parse("spec/models/user_spec.rb")

      assert_equal :rspec, test_file.framework
      assert_equal 3, test_file.test_cases.length
      assert_equal 4, test_file.assertions.length
      assert_equal ["User"], test_file.sut_candidates.flat_map(&:constants)
      assert_includes test_file.test_cases.map(&:id), "spec/models/user_spec.rb[1:1]"
      assert test_file.test_cases.last.metadata[:pending]
    end
  end

  def test_level_zero_report_scores_quality_and_static_redundancy_only
    in_fixture_project do
      config = SixthSense::Config.new
      reports = SixthSense::AnalysisRunner.new(config: config).analyze(paths: ["spec"], level: 0)
      report = reports.fetch(0)
      scores = report.axis_scores.to_h { |score| [score.axis, score] }

      refute scores[:adequacy].measured?
      assert scores[:quality].measured?
      assert scores[:quality].value < 100
      assert scores[:redundancy].measured?
      assert report.findings.any? { |finding| finding.rule_id == "assertion_roulette" }
      assert report.findings.any? { |finding| finding.rule_id == "mystery_guest" }
      assert report.findings.any? { |finding| finding.rule_id == "empty_or_pending" }
    end
  end

  def test_json_reporter_outputs_machine_readable_report
    in_fixture_project do
      reports = SixthSense::AnalysisRunner.new(config: SixthSense::Config.new).analyze(paths: ["spec"], level: 0)
      payload = JSON.parse(SixthSense::Reporters::Json.new.render(reports))

      assert_equal "0.1.0", payload.fetch("version")
      assert_equal "spec/models/user_spec.rb", payload.fetch("reports").fetch(0).fetch("test_file").fetch("path")
    end
  end

  def test_config_load_returns_isolated_defaults
    config = SixthSense::Config.load("missing.yml")
    config.data.fetch("mutation")["mode"] = "matrix"

    assert_equal "score", SixthSense::Config.load("missing.yml").fetch(:mutation, :mode)
  end

  def test_coverage_adequacy_uses_raw_ratio_by_default
    test_file = synthetic_test_file("test/sample_test.rb")
    coverage = SixthSense::Model::CoverageMap.new(
      per_test_lines: { "test/sample_test.rb:test_value" => { "lib/sample.rb" => [1, 2, 3, 4] } },
      per_test_branches: {},
      total_lines: { "lib/sample.rb" => [1, 2, 3, 4, 5, 6, 7, 8] },
      total_branches: nil
    )
    context = SixthSense::AnalysisContext.new(
      config: {},
      coverage_maps: { test_file.path => coverage }
    )

    result = SixthSense::Analyzers::AdequacyCoverage.new.analyze(test_file, context)

    assert_equal 50.0, result.score
  end

  def test_coverage_adequacy_keeps_calibrated_transform_explicit
    test_file = synthetic_test_file("test/sample_test.rb")
    coverage = SixthSense::Model::CoverageMap.new(
      per_test_lines: { "test/sample_test.rb:test_value" => { "lib/sample.rb" => [1, 2, 3, 4] } },
      per_test_branches: {},
      total_lines: { "lib/sample.rb" => [1, 2, 3, 4, 5, 6, 7, 8] },
      total_branches: nil
    )
    context = SixthSense::AnalysisContext.new(
      config: { "adequacy" => { "coverage_transform" => "calibrated", "coverage_gamma" => 0.5 } },
      coverage_maps: { test_file.path => coverage }
    )

    result = SixthSense::Analyzers::AdequacyCoverage.new.analyze(test_file, context)

    assert_equal 29.29, result.score
  end

  def test_plugin_api_registers_adapters_and_analyzers
    original_registry = SixthSense::FrameworkAdapter.registry.dup
    original_analyzers = SixthSense.analyzers.dup
    adapter = Class.new(SixthSense::FrameworkAdapter)
    analyzer = Class.new(SixthSense::Analyzer)

    SixthSense.plugin do |plugin|
      plugin.adapter(:custom, adapter)
      plugin.analyzer(analyzer)
    end

    assert_same adapter, SixthSense::FrameworkAdapter.registry.fetch(:custom)
    assert_includes SixthSense.analyzers, analyzer
  ensure
    SixthSense::FrameworkAdapter.registry.replace(original_registry)
    SixthSense.analyzers.replace(original_analyzers)
  end

  def test_custom_adapter_can_drive_dynamic_runner_commands
    original_registry = SixthSense::FrameworkAdapter.registry.dup
    Dir.mktmpdir do |dir|
      source_path = File.join(dir, "sample.rb")
      test_path = File.join(dir, "sample.custom")
      File.write(source_path, "class Sample\n  def value\n    1\n  end\nend\n")
      File.write(test_path, "custom test")
      test_case = SixthSense::Model::TestCase.new(
        id: "#{test_path}:custom_value",
        description: "custom value",
        location: SixthSense::SourceLocation.new(path: test_path, line: 1, column: 1),
        assertions: [],
        body: "",
        metadata: {}
      )
      test_file = SixthSense::Model::TestFile.new(
        path: test_path,
        framework: :custom,
        test_cases: [test_case],
        sut_candidates: [SixthSense::Model::CodeUnit.new(path: source_path, constants: ["Sample"], methods: ["value"])],
        metadata: {}
      )
      adapter = Class.new(SixthSense::FrameworkAdapter) do
        define_method(:handles?) { |path| path == test_path }
        define_method(:parse) { |_path| test_file }
        define_method(:coverage_test_command) do |test_case:, config:|
          [
            RbConfig.ruby,
            "-rjson",
            "-e",
            "payload = {lines: {ARGV[0] => [3]}, branches: {}, executable_lines: {ARGV[0] => [3, 4]}, executable_branches: {}}; File.write(ENV.fetch('SIXTH_SENSE_COVERAGE_OUTPUT'), JSON.generate(payload))",
            source_path
          ]
        end
        define_method(:checked_coverage_test_command) do |test_case:, config:|
          [
            RbConfig.ruby,
            "-rjson",
            "-e",
            "payload = {executed_lines: {ARGV[0] => [3, 4]}, checked_lines: {ARGV[0] => [3]}}; File.write(ENV.fetch('SIXTH_SENSE_CHECKED_OUTPUT'), JSON.generate(payload))",
            source_path
          ]
        end
      end
      SixthSense::FrameworkAdapter.register(:custom_dynamic, adapter)

      coverage = SixthSense::Runners::CoverageRunner.new.run(test_files: [test_file], isolation: :process).fetch(test_path)
      checked = SixthSense::Runners::CheckedCoverageRunner.new.run(test_files: [test_file]).fetch(test_path)

      assert_includes coverage.per_test_lines.fetch(test_case.id).values.flat_map(&:to_a), 3
      assert_includes checked.executed_lines.values.flat_map(&:to_a), 4
      assert_includes checked.per_test_checked_lines.fetch(test_case.id).values.flat_map(&:to_a), 3
    end
  ensure
    SixthSense::FrameworkAdapter.registry.replace(original_registry) if original_registry
  end

  def test_nested_spec_path_maps_to_nested_fixture_sut
    adapter = SixthSense::Adapters::RSpec.new
    test_file = adapter.parse("test/fixtures/project/spec/models/user_spec.rb")

    assert_equal ["test/fixtures/project/app/models/user.rb"], test_file.sut_candidates.map(&:path)
  end

  def test_minitest_adapter_extracts_test_methods
    in_fixture_project do
      adapter = SixthSense::Adapters::Minitest.new
      test_file = adapter.parse("test/models/user_test.rb")

      assert_equal :minitest, test_file.framework
      assert_equal ["test/models/user_test.rb:test_name"], test_file.test_cases.map(&:id)
      assert_equal 1, test_file.assertions.length
      assert_equal ["app/models/user.rb"], test_file.sut_candidates.map(&:path)
    end
  end

  def test_test_unit_adapter_extracts_test_methods
    in_fixture_project do
      adapter = SixthSense::Adapters::TestUnit.new
      test_file = adapter.parse("test_unit/models/user_test.rb")

      assert_equal :test_unit, test_file.framework
      assert_equal ["test_unit/models/user_test.rb:test_name"], test_file.test_cases.map(&:id)
      assert_equal 1, test_file.assertions.length
      assert_equal ["app/models/user.rb"], test_file.sut_candidates.map(&:path)
    end
  end

  def test_minitest_level_one_collects_coverage
    reports = SixthSense::AnalysisRunner.new(config: SixthSense::Config.new).analyze(
      paths: ["test/fixtures/project/test"],
      level: 1
    )
    scores = reports.fetch(0).axis_scores.to_h { |score| [score.axis, score] }

    assert_equal :minitest, reports.fetch(0).test_file.framework
    assert scores[:adequacy].measured?
  end

  def test_test_unit_level_one_collects_coverage
    reports = SixthSense::AnalysisRunner.new(config: SixthSense::Config.new).analyze(
      paths: ["test/fixtures/project/test_unit"],
      level: 1
    )
    scores = reports.fetch(0).axis_scores.to_h { |score| [score.axis, score] }

    assert_equal :test_unit, reports.fetch(0).test_file.framework
    assert scores[:adequacy].measured?
  end

  def test_adapter_coverage_interface_runs_through_runner
    in_fixture_project do
      adapter = SixthSense::Adapters::RSpec.new
      test_file = adapter.parse("spec/models/user_spec.rb")
      coverage = adapter.run_with_coverage(test_files: [test_file], isolation: :process)

      assert coverage.key?("spec/models/user_spec.rb")
      assert_operator coverage.fetch("spec/models/user_spec.rb").line_coverage_ratio, :>, 0
    end
  end

  def test_coverage_runner_supports_in_process_test_unit
    in_fixture_project do
      test_file = SixthSense::Adapters::TestUnit.new.parse("test_unit/models/user_test.rb")
      coverage = SixthSense::Runners::CoverageRunner.new.run(test_files: [test_file], isolation: :none)

      assert_operator coverage.fetch("test_unit/models/user_test.rb").line_coverage_ratio, :>, 0
    end
  end

  def test_level_one_collects_coverage_and_checked_coverage
    in_fixture_project do
      reports = SixthSense::AnalysisRunner.new(config: SixthSense::Config.new).analyze(
        paths: ["spec"],
        level: 1
      )
      scores = reports.fetch(0).axis_scores.to_h { |score| [score.axis, score] }

      assert scores[:adequacy].measured?
      assert_operator scores[:adequacy].value, :>, 0
      assert_equal :medium, scores[:adequacy].confidence
      assert scores[:redundancy].measured?
    end
  end

  def test_checked_coverage_marks_assertion_subject_execution
    in_fixture_project do
      test_file = SixthSense::Adapters::RSpec.new.parse("spec/models/user_spec.rb")
      checked = SixthSense::Runners::CheckedCoverageRunner.new(config: { "load_path" => "lib" }).run(test_files: [test_file])
      checked_lines = checked.fetch("spec/models/user_spec.rb").per_test_checked_lines.fetch("spec/models/user_spec.rb[1:1]")
      sut_path = checked_lines.keys.find { |path| path.end_with?("app/models/user.rb") }

      assert sut_path
      assert_includes checked_lines.fetch(sut_path), 5
      assert_includes checked_lines.fetch(sut_path), 9
    end
  end

  def test_checked_coverage_marks_minitest_assertion_subject_execution
    in_fixture_project do
      test_file = SixthSense::Adapters::Minitest.new.parse("test/models/user_test.rb")
      checked = SixthSense::Runners::CheckedCoverageRunner.new(config: { "load_path" => "lib" }).run(test_files: [test_file])
      checked_lines = checked.fetch("test/models/user_test.rb").per_test_checked_lines.fetch("test/models/user_test.rb:test_name")
      sut_path = checked_lines.keys.find { |path| path.end_with?("app/models/user.rb") }

      assert sut_path
      assert_includes checked_lines.fetch(sut_path), 5
    end
  end

  def test_checked_coverage_marks_test_unit_assertion_subject_execution
    in_fixture_project do
      test_file = SixthSense::Adapters::TestUnit.new.parse("test_unit/models/user_test.rb")
      checked = SixthSense::Runners::CheckedCoverageRunner.new(config: { "load_path" => "lib" }).run(test_files: [test_file])
      checked_lines = checked.fetch("test_unit/models/user_test.rb").per_test_checked_lines.fetch("test_unit/models/user_test.rb:test_name")
      sut_path = checked_lines.keys.find { |path| path.end_with?("app/models/user.rb") }

      assert sut_path
      assert_includes checked_lines.fetch(sut_path), 5
    end
  end

  def test_checked_coverage_strict_mode_ignores_recent_non_assertion_lines
    Dir.mktmpdir do |dir|
      source_path = File.join(dir, "strict_sample.rb")
      File.write(
        source_path,
        <<~RUBY
          class StrictSample
            def unchecked
              1
            end

            def checked
              2
            end
          end
        RUBY
      )
      load source_path

      Tempfile.create(["sixth_sense_checked", ".json"]) do |file|
        with_env(
          "SIXTH_SENSE_CHECKED_OUTPUT" => file.path,
          "SIXTH_SENSE_SUT_PATHS" => File.expand_path(source_path),
          "SIXTH_SENSE_CHECKED_WINDOW" => "0"
        ) do
          SixthSense::Runners::CheckedCoverageTrace.capture do
            StrictSample.new.unchecked
            assert_wrap { StrictSample.new.checked }
          end
        end

        payload = JSON.parse(File.read(file.path))
        executed = payload.fetch("executed_lines").fetch(source_path)
        checked = payload.fetch("checked_lines").fetch(source_path)

        assert_includes executed, 3
        assert_includes executed, 7
        refute_includes checked, 3
        assert_includes checked, 7
      end
    ensure
      Object.send(:remove_const, :StrictSample) if Object.const_defined?(:StrictSample)
    end
  end

  def test_level_two_reads_kill_matrix_cache
    in_fixture_project do
      reports = SixthSense::AnalysisRunner.new(config: SixthSense::Config.new).analyze(paths: ["spec"], level: 2)
      scores = reports.fetch(0).axis_scores.to_h { |score| [score.axis, score] }

      assert scores[:adequacy].measured?
      assert_equal :high, scores[:adequacy].confidence
      assert_operator scores[:adequacy].value, :>, 0
      assert_equal :high, scores[:redundancy].confidence
    end
  end

  def test_level_two_reports_no_subjects_as_mutation_finding
    test_case = SixthSense::Model::TestCase.new(
      id: "spec/unknown_spec.rb[1:1]",
      description: "unknown",
      location: SixthSense::SourceLocation.new(path: "spec/unknown_spec.rb", line: 1, column: 1),
      assertions: [],
      body: "it { expect(true).to eq(true) }",
      metadata: {}
    )
    test_file = SixthSense::Model::TestFile.new(
      path: "spec/unknown_spec.rb",
      framework: :rspec,
      test_cases: [test_case],
      sut_candidates: [],
      metadata: {}
    )
    context = SixthSense::AnalysisContext.new

    result = SixthSense::Analyzers::AdequacyMutation.new.analyze(test_file, context)

    refute result.measured?
    assert_equal "no_subjects", result.findings.fetch(0).rule_id
  end

  def test_guardrail_detects_threshold_violation
    in_fixture_project do
      config = SixthSense::Config.new(
        "guardrail" => {
          "fail_under" => { "quality" => 99 },
          "require_level" => 0,
          "ratchet" => false,
          "tolerance" => 1.0
        }
      )
      reports = SixthSense::AnalysisRunner.new(config: config).analyze(paths: ["spec"], level: 0)
      evaluation = SixthSense::Guardrail::Evaluator.new(config: config).evaluate(reports, level: 0)

      refute evaluation.passed?
      assert_equal :threshold, evaluation.violations.fetch(0).fetch(:type)
    end
  end

  def test_baseline_update_keeps_better_existing_scores_without_force
    in_fixture_project do
      reports = SixthSense::AnalysisRunner.new(config: SixthSense::Config.new).analyze(paths: ["spec"], level: 0)
      baseline = SixthSense::Guardrail::Baseline.new(
        path: ".sixth_sense_baseline.json",
        data: {
          "version" => 1,
          "generated_at" => nil,
          "level" => 0,
          "files" => {
            "spec/models/user_spec.rb" => { "quality" => 95.0, "redundancy" => 100.0 }
          }
        }
      )
      baseline.update(reports, level: 0, force: false)

      assert_equal 95.0, baseline.data.fetch("files").fetch("spec/models/user_spec.rb").fetch("quality")
    end
  end

  def test_baseline_warns_when_digest_is_unchanged_but_score_moves
    in_fixture_project do
      reports = SixthSense::AnalysisRunner.new(config: SixthSense::Config.new).analyze(paths: ["spec"], level: 0)
      report = reports.fetch(0)
      baseline = SixthSense::Guardrail::Baseline.new(
        path: ".sixth_sense_baseline.json",
        data: {
          "version" => 1,
          "generated_at" => nil,
          "level" => 0,
          "files" => {
            "spec/models/user_spec.rb" => {
              "quality" => report.axis_scores.find { |score| score.axis == :quality }.value + 5.0,
              "digest" => SixthSense::Guardrail::Baseline.new(path: "", data: {}).digest_for(report.test_file)
            }
          }
        }
      )

      warnings = baseline.warnings(reports, current_level: 0, tolerance: 1.0)

      assert_equal :flaky_measurement, warnings.fetch(0).fetch(:type)
    end
  end

  def test_mutant_engine_reports_availability
    engine = SixthSense::Engines::Mutant.new(config: {})
    availability = engine.availability

    assert_includes [true, false], availability.available?
    refute_empty availability.reason
  end

  def test_mutant_engine_matrix_mode_is_available_without_external_mutant
    engine = SixthSense::Engines::Mutant.new(config: { "mode" => "matrix" })
    availability = engine.availability

    assert availability.available?
    assert_match "matrix", availability.reason
  end

  def test_mutant_engine_score_mode_auto_can_use_builtin_fallback
    engine = SixthSense::Engines::Mutant.new(config: { "mode" => "score", "score_engine" => "auto" })
    availability = engine.availability

    assert availability.available?
    refute_empty availability.reason
  end

  def test_mutant_engine_plans_subjects_from_code_units
    unit = SixthSense::Model::CodeUnit.new(path: "app/models/user.rb", constants: ["User"], methods: %w[name age])
    test_file = SixthSense::Model::TestFile.new(path: "spec/models/user_spec.rb", framework: :rspec, test_cases: [], sut_candidates: [unit])
    engine = SixthSense::Engines::Mutant.new(config: { "mode" => "score" })

    plan = engine.plan(sut_units: [unit], test_files: [test_file])

    assert_equal "mutant", plan.engine
    assert_equal "score", plan.mode
    assert_equal ["User", "User#name", "User#age"], plan.subjects
    assert_equal ["spec/models/user_spec.rb"], plan.test_files
  end

  def test_mutant_engine_matrix_mode_writes_kill_matrix
    Dir.mktmpdir do |cache_dir|
      in_fixture_project do
        test_file = SixthSense::Adapters::RSpec.new.parse("spec/models/user_spec.rb")
        engine = SixthSense::Engines::Mutant.new(config: { "mode" => "matrix", "load_path" => "lib", "neutral_runs" => 1 })
        plan = engine.plan(sut_units: test_file.sut_candidates, test_files: [test_file])

        result = engine.run(plan, cache: cache_dir)
        payload = JSON.parse(File.read(File.join(cache_dir, "spec_models_user_spec_rb.json")))
        executed = payload.fetch("subjects").flat_map { |subject| subject.fetch("mutants").flat_map { |mutant| mutant.fetch("executed") } }

        assert result.success?
        assert File.file?(File.join(cache_dir, "spec_models_user_spec_rb.json"))
        assert executed.all? { |id| id.start_with?("spec/models/user_spec.rb") }
      end
    end
  end

  def test_mutant_engine_matrix_mode_runs_minitest_tests
    Dir.mktmpdir do |cache_dir|
      in_fixture_project do
        test_file = SixthSense::Adapters::Minitest.new.parse("test/models/user_test.rb")
        engine = SixthSense::Engines::Mutant.new(config: { "mode" => "matrix", "load_path" => "lib", "neutral_runs" => 1 })
        plan = engine.plan(sut_units: test_file.sut_candidates, test_files: [test_file])

        result = engine.run(plan, cache: cache_dir)
        payload = JSON.parse(File.read(File.join(cache_dir, "test_models_user_test_rb.json")))
        executed = payload.fetch("subjects").flat_map { |subject| subject.fetch("mutants").flat_map { |mutant| mutant.fetch("executed") } }

        assert result.success?
        assert File.file?(File.join(cache_dir, "test_models_user_test_rb.json"))
        assert executed.all? { |id| id.start_with?("test/models/user_test.rb") }
      end
    end
  end

  def test_mutant_engine_matrix_mode_runs_test_unit_tests
    Dir.mktmpdir do |cache_dir|
      in_fixture_project do
        test_file = SixthSense::Adapters::TestUnit.new.parse("test_unit/models/user_test.rb")
        engine = SixthSense::Engines::Mutant.new(config: { "mode" => "matrix", "load_path" => "lib", "neutral_runs" => 1 })
        plan = engine.plan(sut_units: test_file.sut_candidates, test_files: [test_file])

        result = engine.run(plan, cache: cache_dir)
        payload = JSON.parse(File.read(File.join(cache_dir, "test_unit_models_user_test_rb.json")))
        executed = payload.fetch("subjects").flat_map { |subject| subject.fetch("mutants").flat_map { |mutant| mutant.fetch("executed") } }

        assert result.success?
        assert File.file?(File.join(cache_dir, "test_unit_models_user_test_rb.json"))
        assert executed.all? { |id| id.start_with?("test_unit/models/user_test.rb") }
      end
    end
  end

  def test_mutation_matrix_uses_custom_adapter_test_command
    original_registry = SixthSense::FrameworkAdapter.registry.dup
    Dir.mktmpdir do |dir|
      source_path = File.join(dir, "sample.rb")
      test_path = File.join(dir, "sample.custom")
      File.write(
        source_path,
        <<~RUBY
          class Sample
            def value
              return 1
            end
          end
        RUBY
      )
      File.write(test_path, "custom test")
      test_case = SixthSense::Model::TestCase.new(
        id: "#{test_path}:custom_value",
        description: "custom value",
        location: SixthSense::SourceLocation.new(path: test_path, line: 1, column: 1),
        assertions: [],
        body: "",
        metadata: {}
      )
      test_file = SixthSense::Model::TestFile.new(
        path: test_path,
        framework: :custom,
        test_cases: [test_case],
        sut_candidates: [SixthSense::Model::CodeUnit.new(path: source_path, constants: ["Sample"], methods: ["value"])],
        metadata: {}
      )
      adapter = Class.new(SixthSense::FrameworkAdapter) do
        define_method(:handles?) { |path| path == test_path }
        define_method(:parse) { |_path| test_file }
        define_method(:mutation_test_command) do |test_case:, config:|
          [
            RbConfig.ruby,
            "-e",
            "source = File.read(ARGV[0]); exit(source.include?(%q{return 1}) ? 0 : 1)",
            source_path
          ]
        end
      end
      SixthSense::FrameworkAdapter.register(:custom_matrix, adapter)
      plan = SixthSense::MutationPlan.new(
        engine: "mutant",
        mode: "matrix",
        subjects: ["Sample#value"],
        test_files: [test_path],
        source_units: [test_file.sut_candidates.first.to_h]
      )
      producer = SixthSense::MutationMatrixProducer.new(config: { "neutral_runs" => 1 })

      producer.neutral_run!(plan.test_files)
      result = producer.run(plan)
      mutants = result.payload.fetch("subjects").flat_map { |subject| subject.fetch("mutants") }

      assert mutants.any? { |mutant| mutant.fetch("status") == "killed" }
      assert mutants.flat_map { |mutant| mutant.fetch("executed") }.all? { |id| id == test_case.id }
    end
  ensure
    SixthSense::FrameworkAdapter.registry.replace(original_registry) if original_registry
  end

  def test_mutant_engine_matrix_mode_writes_unstable_baseline_cache
    Dir.mktmpdir do |cache_dir|
      plan = SixthSense::MutationPlan.new(
        engine: "mutant",
        mode: "matrix",
        subjects: ["User"],
        test_files: ["missing_spec.rb"],
        source_units: []
      )
      engine = SixthSense::Engines::Mutant.new(config: { "mode" => "matrix", "load_path" => "lib", "neutral_runs" => 1 })

      result = engine.run(plan, cache: cache_dir)
      test_file = SixthSense::Model::TestFile.new(path: "missing_spec.rb", framework: :rspec, test_cases: [], sut_candidates: [])
      matrix = SixthSense::MutationCache.new(root: cache_dir).load(test_file)
      analysis = SixthSense::Analyzers::AdequacyMutation.new.analyze(test_file, SixthSense::AnalysisContext.new(kill_matrices: { test_file.path => matrix }))

      refute result.success?
      refute analysis.measured?
      assert_equal "unstable_baseline", analysis.findings.fetch(0).rule_id
    end
  end

  def test_mutant_engine_returns_structured_failure_for_empty_plan
    plan = SixthSense::MutationPlan.new(
      engine: "mutant",
      mode: "matrix",
      subjects: [],
      test_files: ["spec/models/user_spec.rb"],
      source_units: []
    )
    result = SixthSense::Engines::Mutant.new(config: { "mode" => "matrix" }).run(plan, cache: nil)

    refute result.success?
    assert_includes result.stderr, "no subjects"
  end

  def test_mutant_engine_matrix_mode_records_sampling_metadata
    Dir.mktmpdir do |cache_dir|
      in_fixture_project do
        test_file = SixthSense::Adapters::RSpec.new.parse("spec/models/user_spec.rb")
        engine = SixthSense::Engines::Mutant.new(
          config: {
            "mode" => "matrix",
            "load_path" => "lib",
            "neutral_runs" => 1,
            "max_mutants" => 1
          }
        )
        plan = engine.plan(sut_units: test_file.sut_candidates, test_files: [test_file])

        engine.run(plan, cache: cache_dir)
        payload = JSON.parse(File.read(File.join(cache_dir, "spec_models_user_spec_rb.json")))

        assert payload.dig("metadata", "sampling", "sampled")
        assert_equal 1, payload.dig("metadata", "sampling", "selected_count")
      end
    end
  end

  def test_mutant_engine_matrix_mode_records_operator_exclusions
    Dir.mktmpdir do |cache_dir|
      in_fixture_project do
        test_file = SixthSense::Adapters::RSpec.new.parse("spec/models/user_spec.rb")
        engine = SixthSense::Engines::Mutant.new(
          config: {
            "mode" => "matrix",
            "load_path" => "lib",
            "neutral_runs" => 1,
            "operators" => { "exclude" => ["numeric_literal_increment"] }
          }
        )
        plan = engine.plan(sut_units: test_file.sut_candidates, test_files: [test_file])

        engine.run(plan, cache: cache_dir)
        payload = JSON.parse(File.read(File.join(cache_dir, "spec_models_user_spec_rb.json")))
        mutants = payload.fetch("subjects").flat_map { |subject| subject.fetch("mutants") }

        assert_equal 1, payload.dig("metadata", "sampling", "excluded_count")
        assert mutants.any? { |mutant| mutant.fetch("status") == "skipped" }
      end
    end
  end

  def test_mutation_generator_covers_builtin_operator_catalog
    Dir.mktmpdir do |dir|
      path = File.join(dir, "sample.rb")
      File.write(
        path,
        <<~RUBY
          class Sample
            def call(value)
              return value + 1 if value >= 1 && true
              while value > 10
                break
              end
              value == 1 || false
              value * 2 / 3 % 4
              value.zero?
              "ready"
              "READY".downcase
              /ready/
              1..3
              User.new
              nil
              :ready
              [value]
              {ready: value}
              []
              {}
            end
          end
        RUBY
      )
      unit = SixthSense::Model::CodeUnit.new(path: path, constants: ["Sample"], methods: ["call"])
      plan = SixthSense::MutationPlan.new(engine: "mutant", mode: "matrix", subjects: ["Sample#call"], test_files: [], source_units: [unit.to_h])

      result = SixthSense::MutationMatrixMutantGenerator.new(config: { "max_mutants" => 100 }).generate(plan)
      operators = result.fetch(:mutants).map(&:operator)

      missing = SixthSense::MutationMatrixMutantGenerator::BUILTIN_OPERATORS - operators
      assert_empty missing
      assert result.fetch(:mutants).any? { |mutant| mutant.operator == "method_call_replacement" && mutant.original == "downcase" && mutant.replacement == "upcase" }
    end
  end

  def test_mutation_generator_uses_ast_ranges_instead_of_line_substitution
    Dir.mktmpdir do |dir|
      path = File.join(dir, "sample.rb")
      File.write(
        path,
        <<~RUBY
          class Sample
            def values
              ["keep 1 + 2", 1, 2]
            end
          end
        RUBY
      )
      unit = SixthSense::Model::CodeUnit.new(path: path, constants: ["Sample"], methods: ["values"])
      plan = SixthSense::MutationPlan.new(engine: "mutant", mode: "matrix", subjects: ["Sample#values"], test_files: [], source_units: [unit.to_h])

      result = SixthSense::MutationMatrixMutantGenerator.new(config: { "max_mutants" => 100 }).generate(plan)
      numeric_mutants = result.fetch(:mutants).select { |mutant| mutant.operator.start_with?("numeric_literal") }
      ranges = numeric_mutants.map { |mutant| mutant.metadata.fetch("range") }

      refute numeric_mutants.any? { |mutant| mutant.original.include?("keep") }
      assert_operator ranges.uniq.length, :>, 1
      assert numeric_mutants.all? { |mutant| mutant.metadata.fetch("rewrite") == "range" }
    end
  end

  def test_mutation_generator_skips_condition_negation_for_ternary_expressions
    Dir.mktmpdir do |dir|
      path = File.join(dir, "sample.rb")
      File.write(
        path,
        <<~RUBY
          class Sample
            def value(enabled)
              enabled ? 1 : 0
            end
          end
        RUBY
      )
      unit = SixthSense::Model::CodeUnit.new(path: path, constants: ["Sample"], methods: ["value"])
      plan = SixthSense::MutationPlan.new(engine: "mutant", mode: "matrix", subjects: ["Sample#value"], test_files: [], source_units: [unit.to_h])

      result = SixthSense::MutationMatrixMutantGenerator.new(config: { "max_mutants" => 100 }).generate(plan)
      condition_mutants = result.fetch(:mutants).select { |mutant| mutant.operator == "condition_negation" }

      assert_empty condition_mutants
    end
  end

  def test_mutation_generator_mutates_implicit_return_values
    Dir.mktmpdir do |dir|
      path = File.join(dir, "sample.rb")
      File.write(
        path,
        <<~RUBY
          class Sample
            def value
              1 + 2
            end
          end
        RUBY
      )
      unit = SixthSense::Model::CodeUnit.new(path: path, constants: ["Sample"], methods: ["value"])
      plan = SixthSense::MutationPlan.new(engine: "mutant", mode: "matrix", subjects: ["Sample#value"], test_files: [], source_units: [unit.to_h])

      result = SixthSense::MutationMatrixMutantGenerator.new(config: { "max_mutants" => 100 }).generate(plan)
      return_mutants = result.fetch(:mutants).select { |mutant| mutant.operator == "return_value_nil" }

      assert return_mutants.any? { |mutant| mutant.original == "1 + 2" && mutant.replacement == "nil" }
    end
  end

  def test_mutation_generator_skips_implicit_return_for_method_level_rescue
    Dir.mktmpdir do |dir|
      path = File.join(dir, "sample.rb")
      File.write(
        path,
        <<~RUBY
          class Sample
            def value
              1
            rescue StandardError
              0
            end
          end
        RUBY
      )
      unit = SixthSense::Model::CodeUnit.new(path: path, constants: ["Sample"], methods: ["value"])
      plan = SixthSense::MutationPlan.new(engine: "mutant", mode: "matrix", subjects: ["Sample#value"], test_files: [], source_units: [unit.to_h])

      result = SixthSense::MutationMatrixMutantGenerator.new(config: { "max_mutants" => 100 }).generate(plan)
      return_mutants = result.fetch(:mutants).select { |mutant| mutant.operator == "return_value_nil" }

      assert_empty return_mutants
    end
  end

  def test_mutation_generator_preserves_method_call_blocks
    Dir.mktmpdir do |dir|
      path = File.join(dir, "sample.rb")
      File.write(
        path,
        <<~RUBY
          class Sample
            def values(items)
              items.map { |item| item + 1 }
            end
          end
        RUBY
      )
      unit = SixthSense::Model::CodeUnit.new(path: path, constants: ["Sample"], methods: ["values"])
      plan = SixthSense::MutationPlan.new(engine: "mutant", mode: "matrix", subjects: ["Sample#values"], test_files: [], source_units: [unit.to_h])

      result = SixthSense::MutationMatrixMutantGenerator.new(config: { "max_mutants" => 100 }).generate(plan)
      map_mutant = result.fetch(:mutants).find { |mutant| mutant.operator == "method_call_replacement" && mutant.original == "map" && mutant.replacement == "each" }

      assert map_mutant
      assert_equal "range", map_mutant.metadata.fetch("rewrite")
    end
  end

  def test_mutation_matrix_producer_rewrites_only_mutated_range
    Dir.mktmpdir do |dir|
      source_path = File.join(dir, "sample.rb")
      test_path = File.join(dir, "sample_test.rb")
      File.write(
        source_path,
        <<~RUBY
          class Sample
            def values
              [1, 2]
            end
          end
        RUBY
      )
      File.write(
        test_path,
        <<~RUBY
          require "minitest/autorun"
          require_relative "sample"

          class SampleTest < Minitest::Test
            def test_values
              assert_equal [1, 2], Sample.new.values
            end
          end
        RUBY
      )
      test_case = SixthSense::Model::TestCase.new(
        id: "#{test_path}:test_values",
        description: "test values",
        location: SixthSense::SourceLocation.new(path: test_path, line: 5, column: 5),
        assertions: [],
        body: "",
        metadata: {}
      )
      test_file = SixthSense::Model::TestFile.new(
        path: test_path,
        framework: :minitest,
        test_cases: [test_case],
        sut_candidates: [SixthSense::Model::CodeUnit.new(path: source_path, constants: ["Sample"], methods: ["values"])],
        metadata: {}
      )
      plan = SixthSense::MutationPlan.new(
        engine: "mutant",
        mode: "matrix",
        subjects: ["Sample#values"],
        test_files: [test_path],
        source_units: [test_file.sut_candidates.first.to_h]
      )

      result = SixthSense::MutationMatrixProducer.new(config: { "load_path" => dir, "neutral_runs" => 1 }).run(plan)
      payload = result.payload
      killed = payload.fetch("subjects").flat_map { |subject| subject.fetch("mutants") }.select { |mutant| mutant.fetch("status") == "killed" }

      assert killed.any?
      assert_equal <<~RUBY, File.read(source_path)
        class Sample
          def values
            [1, 2]
          end
        end
      RUBY
    end
  end

  def test_score_mode_cache_supports_adequacy_without_kill_matrix_redundancy
    Dir.mktmpdir do |cache_dir|
      test_file = SixthSense::Model::TestFile.new(path: "spec/models/user_spec.rb", framework: :rspec, test_cases: [], sut_candidates: [])
      unit = SixthSense::Model::CodeUnit.new(path: "app/models/user.rb", constants: ["User"], methods: [])
      plan = SixthSense::MutationPlan.new(
        engine: "mutant",
        mode: "score",
        subjects: ["User"],
        test_files: [test_file.path],
        source_units: [unit.to_h]
      )

      SixthSense::MutationScoreCacheWriter.new(cache: cache_dir).write(plan, stdout: "Mutation score: 75.0%", stderr: "")
      matrix = SixthSense::MutationCache.new(root: cache_dir).load(test_file)

      assert_in_delta 0.75, matrix.mutation_score, 0.001
      refute matrix.matrix?
    end
  end

  def test_score_mode_builtin_runs_minitest_without_external_mutant
    Dir.mktmpdir do |cache_dir|
      in_fixture_project do
        test_file = SixthSense::Adapters::Minitest.new.parse("test/models/user_test.rb")
        engine = SixthSense::Engines::Mutant.new(config: { "mode" => "score", "score_engine" => "builtin", "load_path" => "lib", "neutral_runs" => 1 })
        plan = engine.plan(sut_units: test_file.sut_candidates, test_files: [test_file])

        result = engine.run(plan, cache: cache_dir)
        matrix = SixthSense::MutationCache.new(root: cache_dir).load(test_file)

        assert result.success?
        assert_includes result.stdout, "built_in_matrix"
        assert matrix.mutation_score
        refute matrix.matrix?
      end
    end
  end

  def test_score_mode_builtin_runs_test_unit_without_external_mutant
    Dir.mktmpdir do |cache_dir|
      in_fixture_project do
        test_file = SixthSense::Adapters::TestUnit.new.parse("test_unit/models/user_test.rb")
        engine = SixthSense::Engines::Mutant.new(config: { "mode" => "score", "score_engine" => "builtin", "load_path" => "lib", "neutral_runs" => 1 })
        plan = engine.plan(sut_units: test_file.sut_candidates, test_files: [test_file])

        result = engine.run(plan, cache: cache_dir)
        matrix = SixthSense::MutationCache.new(root: cache_dir).load(test_file)

        assert result.success?
        assert matrix.mutation_score
        refute matrix.matrix?
      end
    end
  end

  def test_timeout_policy_separate_keeps_timeouts_out_of_killed_score
    payload = {
      "version" => 1,
      "engine" => "sixth_sense/matrix",
      "mode" => "matrix",
      "metadata" => { "timeout_policy" => "separate" },
      "subjects" => [
        {
          "expression" => "User",
          "mutants" => [
            {
              "id" => "m-timeout",
              "operator" => "condition_negation",
              "location" => { "file" => "app/models/user.rb", "line" => 1 },
              "status" => "timeout",
              "killed_by" => ["spec/models/user_spec.rb[1:1]"],
              "timed_out" => ["spec/models/user_spec.rb[1:1]"]
            }
          ]
        }
      ]
    }

    Dir.mktmpdir do |cache_dir|
      test_file = SixthSense::Model::TestFile.new(path: "spec/models/user_spec.rb", framework: :rspec, test_cases: [], sut_candidates: [])
      SixthSense::MutationCache.new(root: cache_dir).write(test_file, payload)
      matrix = SixthSense::MutationCache.new(root: cache_dir).load(test_file)

      assert_equal 0.0, matrix.mutation_score
      assert_equal 1.0, matrix.timeout_ratio
    end
  end

  def test_html_reporter_renders_summary
    in_fixture_project do
      reports = SixthSense::AnalysisRunner.new(config: SixthSense::Config.new).analyze(paths: ["spec"], level: 0)
      html = SixthSense::Reporters::Html.new.render(reports)

      assert_includes html, "SixthSense Report"
      assert_includes html, "spec/models/user_spec.rb"
    end
  end

  private

  def synthetic_test_file(path)
    test_case = SixthSense::Model::TestCase.new(
      id: "#{path}:test_value",
      description: "test value",
      location: SixthSense::SourceLocation.new(path: path, line: 1, column: 1),
      assertions: [],
      body: "assert true",
      metadata: {}
    )
    SixthSense::Model::TestFile.new(
      path: path,
      framework: :minitest,
      test_cases: [test_case],
      sut_candidates: [],
      metadata: {}
    )
  end

  def with_env(values)
    previous = values.to_h { |key, _value| [key, ENV[key]] }
    values.each { |key, value| ENV[key] = value }
    yield
  ensure
    previous.each do |key, value|
      value.nil? ? ENV.delete(key) : ENV[key] = value
    end
  end

  def assert_wrap
    yield
  end
end
