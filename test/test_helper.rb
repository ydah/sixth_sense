# frozen_string_literal: true

require "fileutils"
require "tmpdir"

require "minitest/autorun"
require "sixth_sense"
require "sixth_sense/cli"

FIXTURE_ROOT = File.expand_path("fixtures/project", __dir__)

def in_fixture_project
  previous = Dir.pwd
  Dir.chdir(FIXTURE_ROOT)
  yield
ensure
  Dir.chdir(previous)
end
