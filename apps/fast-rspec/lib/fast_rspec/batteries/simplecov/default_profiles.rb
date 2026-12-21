# frozen_string_literal: true

SimpleCov.profiles.define(:bundler_filter) { add_filter '/vendor/bundle/' }

SimpleCov.profiles.define(:hidden_filter) { add_filter %r{\A/\.} }

SimpleCov.profiles.define(:root_filter) do
  add_filter { |file| !SimpleCov::UselessResultsRemover.inside_root?(file.filename) }
end

SimpleCov.profiles.define(:test_frameworks) do
  %w[/test/ /features/ /spec/ /autotest/].each { |dir| add_filter dir }
end

SimpleCov.profiles.define(:rails) do
  load_profile 'test_frameworks'

  add_filter %r{^/config/}
  add_filter %r{^/db/}

  add_group 'Controllers', 'app/controllers'
  add_group 'Channels', 'app/channels'
  add_group 'Models', 'app/models'
  add_group 'Mailers', 'app/mailers'
  add_group 'Helpers', 'app/helpers'
  add_group 'Jobs', %w[app/jobs app/workers]
  add_group 'Libraries', 'lib/'

  track_files '{app,lib}/**/*.rb'
end
