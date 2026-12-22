# frozen_string_literal: true

SimpleCov.profiles.define(:bundler_filter) { skip '/vendor/bundle/' }

SimpleCov.profiles.define(:hidden_filter) { skip(/\A\..*/) }

SimpleCov.profiles.define(:root_filter) do
  skip { |file| !SimpleCov::UselessResultsRemover.inside_root?(file.filename) }
end

SimpleCov.profiles.define(:test_frameworks) { skip %r{\A(test|features|spec|autotest)/} }

SimpleCov.profiles.define(:rails) do
  load_profile 'test_frameworks'

  skip %r{\Aconfig/}
  skip %r{\Adb/}

  group 'Channels', 'app/channels'
  group 'Controllers', 'app/controllers'
  group 'Helpers', 'app/helpers'
  group 'Jobs', %w[app/jobs app/workers]
  group 'Libraries', 'lib/'
  group 'Mailers', 'app/mailers'
  group 'Models', 'app/models'
  group 'Views', 'app/views'

  @tracked_files = '{app,lib}/**/*.rb'
  merge_subprocesses true
end

SimpleCov.profiles.define(:strict) do
  enable_coverage(*%i[branch method].select { |criterion| public_send(:"#{criterion}_coverage_supported?") })
  enable_coverage :eval if coverage_for_eval_supported?
  minimum_coverage(coverage_criteria.to_h { |criterion| [criterion, 100] })
end
