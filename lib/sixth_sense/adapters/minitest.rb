# frozen_string_literal: true

require "prism"

require_relative "../framework_adapter"
require_relative "../model"
require_relative "../source_location"
require_relative "rspec"

module SixthSense
  module Adapters
    class Minitest < FrameworkAdapter
      ASSERTION_PREFIXES = %w[assert refute].freeze

      def handles?(path)
        return false unless path.end_with?("_test.rb")
        return false unless File.file?(path)

        source = File.read(path)
        return false if source.match?(/\bTest::Unit::TestCase\b/)

        source.match?(/\b(Minitest::Test|assert_|refute_|assert\b|refute\b)/)
      end

      def parse(path)
        parsed = Prism.parse_file(path)
        unless parsed.success?
          messages = parsed.errors.map(&:message).join(", ")
          raise Error, "failed to parse #{path}: #{messages}"
        end

        Model::TestFile.new(
          path: path,
          framework: :minitest,
          test_cases: Parser.new(path, parsed.value).test_cases,
          sut_candidates: map_to_sut_path(path),
          metadata: {}
        )
      end

      def run_with_coverage(test_files:, isolation:)
        require_relative "../runners/coverage_runner"

        Runners::CoverageRunner.new.run(test_files: test_files, isolation: isolation)
      end

      def mutation_session(test_files:)
        { framework: :minitest, test_files: test_files.map(&:path), runner: "ruby" }
      end

      def map_to_sut(test_file)
        map_to_sut_path(test_file.path)
      end

      private

      def map_to_sut_path(test_path)
        relative = test_path.tr("\\", "/").sub(%r{\A(?:.*?/)?test/}, "").sub(/_test\.rb\z/, ".rb")
        root = project_root_for(test_path)
        candidates = [File.join("lib", relative), File.join("app", relative), relative]
        if root
          candidates << File.join(root, "lib", relative)
          candidates << File.join(root, "app", relative)
        end
        candidates.uniq.filter_map do |candidate|
          next unless File.file?(candidate)

          Adapters::RSpec::CodeUnitExtractor.new(candidate).code_unit
        end
      end

      def project_root_for(test_path)
        normalized = test_path.tr("\\", "/")
        match = %r{\A(.+?)/test/}.match(normalized)
        match&.[](1)
      end

      class Parser
        def initialize(path, ast)
          @path = path
          @ast = ast
        end

        def test_cases
          cases = []
          walk(@ast) do |node|
            next unless node.is_a?(Prism::DefNode)
            next unless node.name.to_s.start_with?("test_")

            cases << test_case_for(node)
          end
          cases
        end

        private

        def test_case_for(node)
          body = node.slice.to_s
          Model::TestCase.new(
            id: "#{@path}:#{node.name}",
            description: node.name.to_s.tr("_", " "),
            location: location_for(node),
            assertions: assertions_for(node),
            ast: node,
            body: body,
            metadata: {}
          )
        end

        def assertions_for(node)
          assertions = []
          walk(node) do |child|
            next unless child.is_a?(Prism::CallNode)
            next unless assertion_call?(child.name)

            assertions << Model::Assertion.new(
              location: location_for(child),
              matcher: child.name,
              subject_expr: child.arguments&.arguments&.map(&:slice)&.join(", "),
              message: nil
            )
          end
          assertions
        end

        def assertion_call?(name)
          ASSERTION_PREFIXES.any? { |prefix| name.to_s.start_with?(prefix) }
        end

        def walk(node, &block)
          return unless node

          yield node
          node.each_child_node { |child| walk(child, &block) }
        end

        def location_for(node)
          SourceLocation.new(path: @path, line: node.location.start_line, column: node.location.start_column + 1)
        end
      end
    end
  end
end

SixthSense::FrameworkAdapter.register(:minitest, SixthSense::Adapters::Minitest)
