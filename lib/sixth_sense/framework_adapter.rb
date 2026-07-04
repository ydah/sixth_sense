# frozen_string_literal: true

module SixthSense
  class FrameworkAdapter
    class << self
      def register(name, adapter_class)
        registry[name.to_sym] = adapter_class
      end

      def registry
        @registry ||= {}
      end

      def for_path(path)
        registry.values.find { |adapter_class| adapter_class.new.handles?(path) }
      end
    end

    def handles?(_path)
      raise NotImplementedError
    end

    def parse(_path)
      raise NotImplementedError
    end

    def run_with_coverage(test_files:, isolation:)
      raise NotImplementedError
    end

    def mutation_session(test_files:)
      raise NotImplementedError
    end

    def mutation_test_command(test_case:, config:)
      nil
    end

    def coverage_test_command(test_case:, config:)
      nil
    end

    def checked_coverage_test_command(test_case:, config:)
      nil
    end

    def map_to_sut(_test_file)
      raise NotImplementedError
    end

    def assertion_patterns
      []
    end
  end
end
