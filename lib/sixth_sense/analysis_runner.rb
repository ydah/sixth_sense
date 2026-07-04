# frozen_string_literal: true

require_relative "analysis_context"
require_relative "config"
require_relative "framework_adapter"
require_relative "model"
require_relative "mutation_cache"
require_relative "runners/checked_coverage_estimator"
require_relative "runners/checked_coverage_runner"
require_relative "runners/coverage_runner"
require_relative "scoring/aggregator"

module SixthSense
  class AnalysisRunner
    attr_reader :config

    def initialize(config: Config.load)
      @config = config
    end

    def analyze(paths:, level:)
      warnings = []
      test_files = discover(paths).filter_map do |path|
        adapter_class = FrameworkAdapter.for_path(path)
        unless adapter_class
          warnings << "No framework adapter accepted #{path}."
          next
        end

        apply_configured_mapping(adapter_class.new.parse(path))
      rescue Error => error
        warnings << "#{path}: #{error.class}: #{error.message}"
        nil
      end

      coverage_maps = collect_coverage(test_files, level, warnings)
      checked_maps = collect_checked_coverage(test_files, coverage_maps, level, warnings)
      kill_matrices = collect_mutation(test_files, level, warnings)
      context = AnalysisContext.new(
        config: config.data,
        coverage_maps: coverage_maps,
        checked_coverage_maps: checked_maps,
        kill_matrices: kill_matrices,
        warnings: warnings
      )
      aggregator = Scoring::Aggregator.new(level: level)
      test_files.map { |test_file| aggregator.analyze(test_file, context) }
    end

    def discover(paths)
      selected = paths.empty? ? ["spec"] : paths
      selected.flat_map { |path| expand_path(path) }.uniq.sort
    end

    private

    def apply_configured_mapping(test_file)
      mapping = config.fetch(:mapping, test_file.path, default: nil)
      return test_file unless mapping

      explicit_paths = Array(mapping["paths"] || mapping[:paths])
      explicit_units = explicit_paths.filter_map do |path|
        next unless File.file?(path)

        Adapters::RSpec::CodeUnitExtractor.new(path).code_unit
      end
      test_file.sut_candidates = explicit_units unless explicit_units.empty?
      test_file.metadata ||= {}
      test_file.metadata[:mutation_subjects] = Array(mapping["subjects"] || mapping[:subjects])
      test_file
    end

    def collect_coverage(test_files, level, warnings)
      return {} if level < 1 || test_files.empty?
      return {} unless config.fetch(:coverage, :enabled, default: true)

      Runners::CoverageRunner.new(config: config.fetch(:coverage, default: {})).run(test_files: test_files)
    rescue Error, NotImplementedError => error
      warnings << "coverage disabled: #{error.message}"
      {}
    end

    def collect_checked_coverage(test_files, coverage_maps, level, warnings)
      return {} if level < 1 || test_files.empty?

      traced = Runners::CheckedCoverageRunner.new(config: config.fetch(:coverage, default: {})).run(test_files: test_files)
      estimator = Runners::CheckedCoverageEstimator.new
      test_files.each_with_object({}) do |test_file, maps|
        coverage_map = coverage_maps[test_file.path]
        trace_map = traced[test_file.path]
        estimated = coverage_map ? estimator.estimate(test_file, coverage_map) : nil
        maps[test_file.path] = merge_checked_coverage(trace_map, estimated)
      end.reject { |_path, map| map.checked_ratio.nil? }
    rescue Error, NotImplementedError => error
      warnings << "checked coverage trace disabled: #{error.message}"
      estimator = Runners::CheckedCoverageEstimator.new
      test_files.each_with_object({}) do |test_file, maps|
        coverage_map = coverage_maps[test_file.path]
        maps[test_file.path] = estimator.estimate(test_file, coverage_map) if coverage_map
      end
    end

    def merge_checked_coverage(trace_map, estimated)
      return estimated unless trace_map
      return trace_map unless estimated

      checked = trace_map.per_test_checked_lines.merge(estimated.per_test_checked_lines) do |_test_id, traced_lines, estimated_lines|
        merge_line_hashes(traced_lines, estimated_lines)
      end
      executed = merge_line_hashes(trace_map.executed_lines, estimated.executed_lines)
      Model::CheckedCoverageMap.new(per_test_checked_lines: checked, executed_lines: executed)
    end

    def merge_line_hashes(left, right)
      (left.keys + right.keys).uniq.to_h do |path|
        [path, (Array(left[path]) + Array(right[path])).uniq]
      end
    end

    def collect_mutation(test_files, level, warnings)
      return {} if level < 2 || test_files.empty?

      cache = MutationCache.new(root: config.fetch(:mutation, :cache_dir, default: MutationCache::DEFAULT_ROOT))
      test_files.each_with_object({}) do |test_file, matrices|
        matrix = cache.load(test_file)
        if matrix
          matrices[test_file.path] = matrix
        else
          warnings << "mutation cache missing for #{test_file.path}; run a matrix producer and write #{cache.path_for(test_file.path)}"
        end
      end
    end

    def expand_path(path)
      return [path] if File.file?(path)
      return Dir[File.join(path, "**", "*_spec.rb")] + Dir[File.join(path, "**", "*_test.rb")] if File.directory?(path)

      Dir[path]
    end
  end
end
