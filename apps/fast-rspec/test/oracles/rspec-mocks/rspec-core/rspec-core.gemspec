# frozen_string_literal: true

# spec/integration runs `bundle exec rspec`, for which Bundler wants a gem of this name with that
# executable. This one starts ours.
Gem::Specification.new do |spec|
  spec.name = 'rspec-core'
  spec.version = '3.13.0'
  spec.summary = 'Starts the rspec of fast_rspec'
  spec.authors = ['fast_rspec']
  spec.required_ruby_version = '>= 3.2'
  spec.bindir = 'exe'
  spec.executables = ['rspec']
  spec.metadata['rubygems_mfa_required'] = 'true'
end
