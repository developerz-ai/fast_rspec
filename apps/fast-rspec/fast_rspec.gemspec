# frozen_string_literal: true

require_relative 'lib/fast_rspec/version'

Gem::Specification.new do |spec|
  spec.name    = 'fast_rspec'
  spec.version = FastRspec::VERSION
  spec.authors = ['developerz.ai']
  spec.email   = ['admin@developerz.ai']

  spec.summary     = 'Drop-in RSpec and Minitest on one parallel engine, with the test stack built in.'
  spec.description = 'One gem line in place of rspec, rspec-rails, minitest, factory_bot, faker, vcr, webmock, ' \
                     'database_cleaner and simplecov: the same public APIs, rebuilt without runtime ' \
                     'dependencies, running on every core (copy-on-write forks on CRuby, threads on JRuby ' \
                     'and TruffleRuby). shoulda, Capybara, Devise and Sidekiq are set up for you.'
  spec.homepage = 'https://github.com/developerz-ai/fast_rspec'
  spec.license  = 'MIT'
  spec.required_ruby_version = '>= 3.2.0'

  spec.metadata['source_code_uri'] = spec.homepage
  spec.metadata['changelog_uri']   = "#{spec.homepage}/blob/main/CHANGELOG.md"
  spec.metadata['bug_tracker_uri'] = "#{spec.homepage}/issues"
  spec.metadata['rubygems_mfa_required'] = 'true'

  # Everything under lib/ but build products: templates, rake files and Faker's locale data
  # (with its LICENSE) ship too. README.md and CHANGELOG.md remain repo-root docs.
  spec.files = Dir['lib/**/*', 'ext/fast_rspec/*.{c,h,rb}', 'exe/*', 'LICENSE'].select { |path| File.file?(path) }
                                                                               .grep_v(/\.(?:so|bundle)\z/)
  spec.bindir        = 'exe'
  spec.executables   = %w[fast_rspec minitest rspec]
  # lib/compat holds upstream's require paths. First, so that they win over a gem of that name.
  spec.require_paths = ['lib/compat', 'lib']

  # C fast path on CRuby; extconf writes a no-op Makefile elsewhere → PureRuby twin.
  spec.extensions = ['ext/fast_rspec/extconf.rb']

  # Zero runtime dependencies, ever. See docs/idea/02-architecture.md.
end
