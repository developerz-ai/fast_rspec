# frozen_string_literal: true

module FastRspec
  # Apart from base.rb, which changes the load path: Minitest 5 loads our plugin files into
  # upstream's own Minitest too, and they have to ask first.
  class << self
    # Our Minitest is told from upstream's by a method only it has.
    def upstream_minitest? = defined?(::Minitest::Runnable) && !::Minitest.respond_to?(:legacy_api?)

    # Of all the files of one name in the gems installed, Minitest 5 loads the first only, which by name is ours. So
    # that of another gem, such as minitest-server, would be missing from a run that is not even ours. With
    # Bundler nobody gets here who has not named us.
    def leaves_plugin_to_upstream?(file)
      return false unless upstream_minitest?
      return true if defined?(::Bundler)

      others = Gem.find_files("minitest/#{File.basename(file)}").reject { |path| path.include?('/lib/compat/') }
      require others.first if others.any?
      true
    end
  end
end
