# frozen_string_literal: true

require "optparse"
require "json"

require_relative "analysis_runner"
require_relative "changed_files"
require_relative "config"
require_relative "engines/mutant"
require_relative "guardrail/baseline"
require_relative "guardrail/evaluator"
require_relative "mutation_cache"
require_relative "reporters/console"
require_relative "reporters/json"
require_relative "reporters/markdown"
require_relative "reporters/sarif"
require_relative "reporters/html"

module SixthSense
  class CLI
    def run(argv)
      command = argv.shift || "analyze"
      case command
      when "analyze" then analyze(argv)
      when "guard" then guard(argv)
      when "baseline" then baseline(argv)
      when "explain" then explain(argv)
      when "calibrate" then calibrate(argv)
      when "mutation-plan" then mutation_plan(argv)
      when "mutation-run" then mutation_run(argv)
      else
        warn "Unknown command: #{command}"
        2
      end
    end

    private

    def analyze(argv)
      options = parse_analysis_options(argv)
      reports = run_analysis(argv, options)
      write_report(reports, options)
      0
    end

    def guard(argv)
      options = parse_analysis_options(argv)
      options[:level] ||= Config.load(options[:config_path]).fetch(:guardrail, :require_level, default: 0).to_i
      guard_config = Config.load(options[:config_path])
      diff_ref = options[:diff] || (guard_config.fetch(:guardrail, :diff_only, default: false) && guard_config.fetch(:guardrail, :diff_ref, default: "origin/main"))
      paths = diff_ref ? ChangedFiles.test_files(diff_ref) : argv
      reports = run_analysis(paths, options)
      write_report(reports, options)

      config = Config.load(options[:config_path])
      evaluation = Guardrail::Evaluator.new(config: config).evaluate(reports, level: options[:level])
      print_guard_violations(evaluation)
      evaluation.passed? ? 0 : 1
    end

    def baseline(argv)
      options = parse_analysis_options(argv)
      reports = run_analysis(argv, options)
      baseline = Guardrail::Baseline.load
      baseline.update(reports, level: options[:level], force: options[:force])
      baseline.write
      puts "Updated #{Guardrail::Baseline::DEFAULT_PATH}"
      0
    end

    def explain(argv)
      analyzer_id = argv.shift
      analyzer = SixthSense.analyzers.find { |item| item.analyzer_id == analyzer_id }
      unless analyzer
        warn "Unknown analyzer: #{analyzer_id}"
        return 2
      end

      puts "#{analyzer.analyzer_id} axis=#{analyzer.axis} level=#{analyzer.level}"
      analyzer.references.each do |reference|
        doi = reference.doi ? " doi:#{reference.doi}" : ""
        puts "- #{reference.authors} (#{reference.year}). #{reference.title}. #{reference.venue}.#{doi}"
      end
      0
    end

    def mutation_plan(argv)
      options = parse_analysis_options(argv)
      config = Config.load(options[:config_path])
      apply_mutation_mode(config, options)
      runner = AnalysisRunner.new(config: config)
      test_files = runner.discover(argv).filter_map do |path|
        adapter_class = FrameworkAdapter.for_path(path)
        adapter_class&.new&.parse(path)
      end
      engine = Engines::Mutant.new(config: config.fetch(:mutation, default: {}))
      available = engine.availability
      warn "mutation engine unavailable: #{available.reason}" unless available.available?
      plan = engine.plan(sut_units: test_files.flat_map(&:sut_candidates), test_files: test_files)
      puts JSON.pretty_generate(
        {
          availability: { available: available.available?, reason: available.reason },
          plan: plan.to_h
        }
      )
      available.available? ? 0 : 1
    end

    def mutation_run(argv)
      options = parse_analysis_options(argv)
      config = Config.load(options[:config_path])
      apply_mutation_mode(config, options)
      runner = AnalysisRunner.new(config: config)
      test_files = runner.discover(argv).filter_map do |path|
        adapter_class = FrameworkAdapter.for_path(path)
        adapter_class&.new&.parse(path)
      end
      engine = Engines::Mutant.new(config: config.fetch(:mutation, default: {}))
      plan = engine.plan(sut_units: test_files.flat_map(&:sut_candidates), test_files: test_files)
      result = engine.run(plan, cache: config.fetch(:mutation, :cache_dir, default: MutationCache::DEFAULT_ROOT))
      puts JSON.pretty_generate(result.to_h)
      result.success? ? 0 : 1
    end

    def calibrate(argv)
      options = parse_analysis_options(argv)
      level1 = run_analysis(argv, options.merge(level: 1, format: options[:format]))
      level2 = run_analysis(argv, options.merge(level: 2, format: options[:format]))
      pairs = level1.zip(level2).filter_map do |left, right|
        coverage = left.axis_scores.find { |score| score.axis == :adequacy }
        mutation = right.axis_scores.find { |score| score.axis == :adequacy }
        [coverage.value, mutation.value] if coverage&.measured? && mutation&.measured?
      end
      pairs = pairs.first(options[:sample]) if options[:sample]
      rho = spearman(pairs)
      recommendation = rho.nil? || rho < 0.5 ? "require_level: 2" : "require_level: 1"
      puts JSON.pretty_generate({ sample_size: pairs.length, spearman_rho: rho, recommendation: recommendation })
      0
    end

    def parse_analysis_options(argv)
      options = {
        format: "console",
        level: 0,
        config_path: ".sixth_sense.yml"
      }
      parser = OptionParser.new do |opts|
        opts.on("--level LEVEL", Integer) { |value| options[:level] = value }
        opts.on("--format FORMAT") { |value| options[:format] = value }
        opts.on("-o", "--output PATH") { |value| options[:output] = value }
        opts.on("--config PATH") { |value| options[:config_path] = value }
        opts.on("--diff REF") { |value| options[:diff] = value }
        opts.on("--all") { options[:all] = true }
        opts.on("--force") { options[:force] = true }
        opts.on("--sample N", Integer) { |value| options[:sample] = value }
        opts.on("--mutation-mode MODE") { |value| options[:mutation_mode] = value }
        opts.on("--score-engine ENGINE") { |value| options[:score_engine] = value }
      end
      parser.parse!(argv)
      options
    end

    def run_analysis(paths, options)
      config = Config.load(options[:config_path])
      selected_paths = options[:all] ? [] : paths
      AnalysisRunner.new(config: config).analyze(paths: selected_paths, level: options[:level])
    end

    def apply_mutation_mode(config, options)
      config.data["mutation"] ||= {}
      config.data["mutation"]["mode"] = options[:mutation_mode] if options[:mutation_mode]
      config.data["mutation"]["score_engine"] = options[:score_engine] if options[:score_engine]
    end

    def write_report(reports, options)
      rendered = reporter_for(options[:format]).render(reports)
      if options[:output]
        File.write(options[:output], rendered)
      else
        puts rendered
      end
    end

    def reporter_for(format)
      case format
      when "console" then Reporters::Console.new
      when "json" then Reporters::Json.new
      when "markdown" then Reporters::Markdown.new
      when "sarif" then Reporters::Sarif.new
      when "html" then Reporters::Html.new
      else
        raise Error, "unknown format: #{format}"
      end
    end

    def print_guard_violations(evaluation)
      evaluation.violations.each do |violation|
        warn "guard violation: #{violation}"
      end
      evaluation.baseline_violations.each do |violation|
        warn "ratchet violation: #{violation}"
      end
      evaluation.warnings.each do |warning|
        warn "guard warning: #{warning}"
      end
    end

    def spearman(pairs)
      return nil if pairs.length < 2

      left_ranks = ranks(pairs.map(&:first))
      right_ranks = ranks(pairs.map(&:last))
      mean_left = left_ranks.sum / left_ranks.length.to_f
      mean_right = right_ranks.sum / right_ranks.length.to_f
      numerator = left_ranks.zip(right_ranks).sum { |left, right| (left - mean_left) * (right - mean_right) }
      denominator = Math.sqrt(left_ranks.sum { |left| (left - mean_left)**2 } * right_ranks.sum { |right| (right - mean_right)**2 })
      return nil if denominator.zero?

      (numerator / denominator).round(4)
    end

    def ranks(values)
      sorted = values.each_with_index.sort_by(&:first)
      ranks = Array.new(values.length)
      sorted.each_with_index { |(_value, original_index), rank| ranks[original_index] = rank + 1 }
      ranks
    end
  end
end
