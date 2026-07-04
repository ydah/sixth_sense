# frozen_string_literal: true

require "prism"

require_relative "../framework_adapter"
require_relative "../model"
require_relative "../source_location"

module SixthSense
  module Adapters
    class RSpec < FrameworkAdapter
      GROUP_NAMES = %i[describe context feature].freeze
      EXAMPLE_NAMES = %i[it specify example scenario].freeze
      PENDING_EXAMPLE_NAMES = %i[xit xspecify xexample pending skip].freeze
      SHARED_GROUP_NAMES = %i[shared_examples shared_examples_for shared_context].freeze
      SHARED_USAGE_NAMES = %i[it_behaves_like it_should_behave_like include_examples include_context].freeze
      FIXTURE_NAMES = %i[let let! subject subject! before around].freeze

      def handles?(path)
        return false unless path.end_with?("_spec.rb")
        return false unless File.file?(path)

        source = File.read(path)
        source.match?(/\b(RSpec\.)?(describe|context|it|specify|example)\b/)
      end

      def parse(path)
        source = File.read(path)
        parsed = Prism.parse(source)
        unless parsed.success?
          messages = parsed.errors.map(&:message).join(", ")
          raise Error, "failed to parse #{path}: #{messages}"
        end

        test_file = Model::TestFile.new(
          path: path,
          framework: :rspec,
          test_cases: Parser.new(path, parsed.value).test_cases,
          sut_candidates: [],
          metadata: {}
        )
        test_file.sut_candidates = map_to_sut(test_file)
        test_file
      end

      def run_with_coverage(test_files:, isolation:)
        require_relative "../runners/coverage_runner"

        Runners::CoverageRunner.new.run(test_files: test_files, isolation: isolation)
      end

      def mutation_session(test_files:)
        {
          framework: :rspec,
          test_files: test_files.map(&:path),
          runner: "mutant-rspec"
        }
      end

      def map_to_sut(test_file)
        conventional_sut_paths(test_file.path).filter_map do |candidate|
          next unless File.file?(candidate)

          CodeUnitExtractor.new(candidate).code_unit
        end
      end

      def assertion_patterns
        %i[expect is_expected should should_not]
      end

      private

      def conventional_sut_paths(spec_path)
        relative = spec_relative_path(spec_path).sub(/_spec\.rb\z/, ".rb")
        root = project_root_for(spec_path)
        candidates = [
          File.join("lib", relative),
          File.join("app", relative),
          relative
        ]
        if root
          candidates << File.join(root, "lib", relative)
          candidates << File.join(root, "app", relative)
        end
        candidates.uniq
      end

      def spec_relative_path(spec_path)
        normalized = spec_path.tr("\\", "/")
        return normalized.sub(%r{\Aspec/}, "") if normalized.start_with?("spec/")

        normalized.sub(%r{\A.*?/spec/}, "")
      end

      def project_root_for(spec_path)
        normalized = spec_path.tr("\\", "/")
        match = %r{\A(.+?)/spec/}.match(normalized)
        match&.[](1)
      end

      class Parser
        def initialize(path, ast)
          @path = path
          @ast = ast
          @shared_examples = {}
        end

        def test_cases
          cases = []
          process_statements(@ast.statements, [], [], [], cases)
          cases
        end

        private

        def process_statements(statements, index_stack, descriptions, fixtures, cases)
          return unless statements

          counter = 0
          statements.body.each do |node|
            if call_node?(node) && shared_definition_call?(node)
              @shared_examples[description_for(node)] = {
                body: node.block&.body,
                descriptions: descriptions + [description_for(node)],
                fixtures: fixtures.dup
              }
            elsif call_node?(node) && fixture_call?(node)
              fixtures << fixture_metadata(node)
            elsif call_node?(node) && (group_call?(node) || example_call?(node) || shared_usage_call?(node))
              counter += 1
              process_rspec_call(node, index_stack + [counter], descriptions, fixtures, cases)
            else
              process_nested(node, index_stack, descriptions, fixtures, cases)
            end
          end
        end

        def process_nested(node, index_stack, descriptions, fixtures, cases)
          node.each_child_node do |child|
            if child.respond_to?(:body) && child.body.respond_to?(:body)
              process_statements(child.body, index_stack, descriptions, fixtures.dup, cases)
            elsif child.respond_to?(:statements)
              process_statements(child.statements, index_stack, descriptions, fixtures.dup, cases)
            else
              process_nested(child, index_stack, descriptions, fixtures, cases)
            end
          end
        end

        def process_rspec_call(node, index_stack, descriptions, fixtures, cases)
          if group_call?(node)
            group_description = description_for(node)
            process_statements(node.block&.body, index_stack, descriptions + [group_description], fixtures.dup, cases)
            return
          end

          if shared_usage_call?(node)
            expand_shared_usage(node, index_stack, descriptions, fixtures, cases)
            return
          end

          cases << build_test_case(node, index_stack, descriptions, fixtures)
        end

        def expand_shared_usage(node, index_stack, descriptions, fixtures, cases)
          shared = @shared_examples[description_for(node)]
          unless shared
            cases << build_test_case(node, index_stack, descriptions, fixtures)
            return
          end

          process_statements(
            shared[:body],
            index_stack,
            descriptions + [description_for(node)],
            fixtures + shared[:fixtures],
            cases
          )
        end

        def build_test_case(node, index_stack, descriptions, fixtures)
          body_node = node.block&.body
          description = (descriptions + [description_for(node)]).compact.reject(&:empty?).join(" ")
          body = node.block&.slice.to_s
          assertions = body_node ? extract_assertions(body_node) : []
          metadata = metadata_for(node)
          metadata[:fixtures] = fixtures.dup
          metadata[:shared_usage] = true if shared_usage_call?(node)
          metadata[:pending] = true if PENDING_EXAMPLE_NAMES.include?(node.name) || (node.block.nil? && !shared_usage_call?(node))

          Model::TestCase.new(
            id: "#{@path}[#{index_stack.join(":")}]",
            description: description,
            location: location_for(node),
            assertions: assertions,
            ast: node,
            body: body,
            metadata: metadata
          )
        end

        def extract_assertions(node)
          assertions = []
          walk(node) do |child|
            assertion = assertion_from(child)
            assertions << assertion if assertion
          end
          assertions
        end

        def assertion_from(node)
          return unless call_node?(node)

          if %i[to not_to to_not].include?(node.name) && expect_receiver?(node.receiver)
            matcher_node = node.arguments&.arguments&.first
            return Model::Assertion.new(
              location: location_for(node),
              matcher: matcher_name(matcher_node),
              subject_expr: subject_expression(node.receiver),
              message: expectation_message(node.receiver)
            )
          end

          return unless %i[should should_not].include?(node.name)

          matcher_node = node.arguments&.arguments&.first
          Model::Assertion.new(
            location: location_for(node),
            matcher: matcher_name(matcher_node),
            subject_expr: node.receiver&.slice.to_s,
            message: nil
          )
        end

        def expect_receiver?(receiver)
          call_node?(receiver) && %i[expect is_expected].include?(receiver.name)
        end

        def subject_expression(receiver)
          return "is_expected" if receiver.name == :is_expected

          receiver.arguments&.arguments&.first&.slice.to_s
        end

        def expectation_message(receiver)
          receiver.arguments&.arguments&.[](1)&.slice&.delete_prefix("\"")&.delete_suffix("\"")
        end

        def matcher_name(node)
          return :unknown unless node
          return node.name if call_node?(node)

          node.slice.to_sym
        end

        def walk(node, &block)
          return unless node

          yield node
          node.each_child_node { |child| walk(child, &block) }
        end

        def metadata_for(node)
          args = node.arguments&.arguments || []
          args.drop(1).each_with_object({}) do |arg, metadata|
            case arg
            when Prism::SymbolNode
              metadata[arg.unescaped.to_sym] = true
            when Prism::KeywordHashNode, Prism::HashNode
              metadata[:hash] = arg.slice
            end
          end
        end

        def fixture_metadata(node)
          {
            type: node.name,
            name: fixture_name(node),
            ivars: node.block&.slice.to_s.scan(/@\w+/).uniq,
            body: node.block&.slice.to_s,
            location: location_for(node).to_h
          }
        end

        def fixture_name(node)
          first = node.arguments&.arguments&.first
          return nil unless first
          return first.unescaped.to_s if first.respond_to?(:unescaped)

          first.slice.to_s
        end

        def description_for(node)
          first = node.arguments&.arguments&.first
          return "" unless first
          return first.unescaped if first.respond_to?(:unescaped)

          first.slice.to_s
        end

        def group_call?(node)
          GROUP_NAMES.include?(node.name)
        end

        def example_call?(node)
          EXAMPLE_NAMES.include?(node.name) || PENDING_EXAMPLE_NAMES.include?(node.name)
        end

        def shared_usage_call?(node)
          SHARED_USAGE_NAMES.include?(node.name)
        end

        def shared_definition_call?(node)
          SHARED_GROUP_NAMES.include?(node.name)
        end

        def fixture_call?(node)
          FIXTURE_NAMES.include?(node.name)
        end

        def call_node?(node)
          node.is_a?(Prism::CallNode)
        end

        def location_for(node)
          SourceLocation.new(
            path: @path,
            line: node.location.start_line,
            column: node.location.start_column + 1
          )
        end
      end

      class CodeUnitExtractor
        def initialize(path)
          @path = path
          @ast = Prism.parse_file(path).value
        end

        def code_unit
          constants = []
          methods = []
          walk(@ast) do |node|
            constants << constant_name(node) if node.is_a?(Prism::ClassNode) || node.is_a?(Prism::ModuleNode)
            methods << node.name.to_s if node.is_a?(Prism::DefNode)
          end

          Model::CodeUnit.new(
            path: @path,
            constants: constants.compact.uniq,
            methods: methods.compact.uniq
          )
        end

        private

        def constant_name(node)
          node.constant_path.slice
        end

        def walk(node, &block)
          return unless node

          yield node
          node.each_child_node { |child| walk(child, &block) }
        end
      end
    end
  end
end

SixthSense::FrameworkAdapter.register(:rspec, SixthSense::Adapters::RSpec)
