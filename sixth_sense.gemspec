# frozen_string_literal: true

require_relative "lib/sixth_sense/version"

Gem::Specification.new do |spec|
  spec.name = "sixth_sense"
  spec.version = SixthSense::VERSION
  spec.authors = ["Yudai Takada"]
  spec.email = ["t.yudai92@gmail.com"]

  spec.summary = "Evidence-based test suite adequacy analysis for Ruby test files."
  spec.description = "Evaluates adequacy, redundancy, and maintainability of Ruby test suites using coverage, checked coverage, mutation data, and test-smell analysis."
  spec.homepage = "https://github.com/ydah/sixth_sense"
  spec.license = "MIT"
  spec.required_ruby_version = ">= 3.2.0"

  spec.metadata["homepage_uri"] = spec.homepage
  spec.metadata["source_code_uri"] = "#{spec.homepage}/tree/main"
  spec.metadata["rubygems_mfa_required"] = "true"

  spec.files = Dir[
    "docs/**/*.md",
    "lib/**/*.rb",
    "exe/*",
    "README.md",
    "LICENSE.txt"
  ].select { |path| File.file?(path) }
  spec.bindir = "exe"
  spec.executables = spec.files.grep(%r{\Aexe/}) { |f| File.basename(f) }
  spec.require_paths = ["lib"]

  spec.add_dependency "prism", ">= 0.24"
end
