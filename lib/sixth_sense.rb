# frozen_string_literal: true

require_relative "sixth_sense/version"

module SixthSense
  class Error < StandardError; end

  class Plugin
    def adapter(name, adapter_class)
      FrameworkAdapter.register(name, adapter_class)
    end

    def analyzer(analyzer_class)
      SixthSense.register_analyzer(analyzer_class)
    end
  end

  class << self
    def analyzers
      @analyzers ||= []
    end

    def register_analyzer(analyzer_class)
      return if analyzers.include?(analyzer_class)

      analyzers << analyzer_class
    end

    def plugin
      registry = Plugin.new
      yield registry if block_given?
      registry
    end
  end
end

require_relative "sixth_sense/source_location"
require_relative "sixth_sense/model"
require_relative "sixth_sense/result"
require_relative "sixth_sense/framework_adapter"
require_relative "sixth_sense/analyzer"
require_relative "sixth_sense/analysis_context"
require_relative "sixth_sense/adapters/rspec"
require_relative "sixth_sense/adapters/test_unit"
require_relative "sixth_sense/adapters/minitest"
require_relative "sixth_sense/analyzers/quality_test_smells"
require_relative "sixth_sense/analyzers/quality_assertion_density"
require_relative "sixth_sense/analyzers/quality_flakiness"
require_relative "sixth_sense/analyzers/adequacy_coverage"
require_relative "sixth_sense/analyzers/adequacy_mutation"
require_relative "sixth_sense/analyzers/adequacy_checked_coverage"
require_relative "sixth_sense/analyzers/redundancy_coverage"
require_relative "sixth_sense/analyzers/redundancy_mutation"
require_relative "sixth_sense/analyzers/redundancy_clone"
require_relative "sixth_sense/scoring/aggregator"
require_relative "sixth_sense/reporters/console"
require_relative "sixth_sense/reporters/json"
require_relative "sixth_sense/reporters/markdown"
require_relative "sixth_sense/reporters/sarif"
require_relative "sixth_sense/reporters/html"
require_relative "sixth_sense/config"
require_relative "sixth_sense/analysis_runner"
require_relative "sixth_sense/mutation_engine"
require_relative "sixth_sense/mutation_cache"
require_relative "sixth_sense/mutation_matrix_mutant_generator"
require_relative "sixth_sense/mutation_matrix_producer"
require_relative "sixth_sense/mutation_score_cache_writer"
require_relative "sixth_sense/runners/coverage_runner"
require_relative "sixth_sense/runners/minitest_coverage_probe"
require_relative "sixth_sense/runners/test_unit_coverage_probe"
require_relative "sixth_sense/runners/minitest_checked_coverage_probe"
require_relative "sixth_sense/runners/test_unit_checked_coverage_probe"
require_relative "sixth_sense/runners/checked_coverage_runner"
require_relative "sixth_sense/runners/checked_coverage_estimator"
