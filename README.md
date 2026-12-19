<div align="center">

# SixthSense

<p align="center">
  <a href="https://rubygems.org/gems/sixth_sense"><img src="https://img.shields.io/gem/v/sixth_sense?style=flat-square&amp;label=gem&amp;color=319e8c&amp;logo=rubygems&amp;logoColor=white" alt="RubyGems version"></a>
  <a href="https://rubygems.org/gems/sixth_sense"><img src="https://img.shields.io/gem/dt/sixth_sense?style=flat-square&amp;label=downloads&amp;color=4d69af" alt="Total RubyGems downloads"></a>
  <a href="sixth_sense.gemspec"><img src="https://img.shields.io/badge/Ruby-3.2%2B-cc342d?style=flat-square&amp;logo=ruby&amp;logoColor=white" alt="Ruby &gt;= 3.2.0"></a>
  <a href="https://github.com/ydah/sixth_sense/actions/workflows/main.yml"><img src="https://img.shields.io/github/actions/workflow/status/ydah/sixth_sense/main.yml?style=flat-square&amp;branch=main&amp;label=CI" alt="CI status"></a>
  <a href="LICENSE.txt"><img src="https://img.shields.io/badge/license-MIT-356aa0?style=flat-square" alt="MIT license"></a>
</p>

<p align="center">
  <a href="https://github.com/ydah/sixth_sense/actions/workflows/codeql.yml"><img src="https://img.shields.io/github/actions/workflow/status/ydah/sixth_sense/codeql.yml?style=flat-square&amp;branch=main&amp;label=CodeQL" alt="CodeQL status"></a>
  <a href="https://github.com/ydah/sixth_sense/actions/workflows/zizmor.yml"><img src="https://img.shields.io/github/actions/workflow/status/ydah/sixth_sense/zizmor.yml?style=flat-square&amp;branch=main&amp;label=zizmor" alt="zizmor status"></a>
  <a href="https://github.com/ydah/sixth_sense/issues"><img src="https://img.shields.io/github/issues/ydah/sixth_sense?style=flat-square&amp;label=issues" alt="Open issues"></a>
</p>

<p align="center">
  <a href="#installation">Installation</a> · <a href="#usage">Usage</a> · <a href="#documentation">Documentation</a> · <a href="#configuration">Configuration</a> · <a href="#development">Development</a>
</p>

</div>

Evidence-based test suite adequacy analysis for Ruby projects.

SixthSense scores test files across three axes:

- Adequacy: coverage, checked coverage, and mutation score where available.
- Redundancy: coverage- and mutation-requirement overlap, plus static clone detection.
- Quality: test smells, assertion density, and flaky-test triggers.

## Installation

Add the gem to your application's Gemfile:

```ruby
gem "sixth_sense"
```

Then install dependencies:

```sh
bundle install
```

For local development from this repository:

```sh
bundle install
rake test
```

## Usage

Run a static quality and redundancy pass:

```sh
ruby -Ilib exe/sixth_sense analyze spec --level 0
```

Run coverage and checked-coverage analysis:

```sh
ruby -Ilib exe/sixth_sense analyze spec --level 1 --format json
```

Run Level 2 analysis after producing mutation cache data:

```sh
ruby -Ilib exe/sixth_sense mutation-run spec --mutation-mode matrix
ruby -Ilib exe/sixth_sense analyze spec --level 2
```

Use guard mode in CI:

```sh
ruby -Ilib exe/sixth_sense guard --diff origin/main
```

Explain an analyzer and its references:

```sh
ruby -Ilib exe/sixth_sense explain adequacy/mutation
```

## Documentation

- [Scoring rationale and research basis](docs/scoring-rationale.md)

## Capabilities

- RSpec, Minitest, and test-unit discovery and parsing.
- Per-example coverage through subprocess probes, plus in-process coverage mode.
- TracePoint checked coverage with windowed and strict modes.
- Built-in mutation matrix producer for RSpec, Minitest, and test-unit.
- External `mutant` score ingestion when available.
- Console, JSON, Markdown, HTML, and SARIF reports.
- Baseline ratcheting for gradual adoption.
- Plugin hooks for custom adapters and analyzers.

## Configuration

Create `.sixth_sense.yml` when defaults need to be adjusted:

```yaml
guardrail:
  fail_under:
    adequacy: 70
    redundancy: 60
    quality: 75
  require_level: 1
  ratchet: true
  tolerance: 1.0
coverage:
  enabled: true
  load_path: lib
  checked_mode: windowed # windowed | strict
  checked_window: 20
adequacy:
  coverage_transform: raw # raw | calibrated
  coverage_gamma: 0.5
mutation:
  cache_dir: .sixth_sense_cache/kill_matrix
  mode: score # score | matrix
  score_engine: auto # auto | mutant | builtin
  timeout: 10
  timeout_policy: killed # killed | separate
  max_mutants: 500
  equivalent_threshold: 0.2
  operators:
    exclude: []
```

## Development

Run the test suite:

```sh
rake test
```

Build the gem locally:

```sh
gem build sixth_sense.gemspec
```

## License

SixthSense is available under the MIT License.
