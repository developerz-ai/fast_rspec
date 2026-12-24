# frozen_string_literal: true

module FastRspec
  class Doctor
    class Gemfile < Manifest
      CALL = 'gem'

      private

      def read(text)
        ::Bundler.clear_gemspec_cache
        ::Bundler.ui.silence do
          dsl = ::Bundler::Dsl.new
          dsl.eval_gemfile(Pathname(@source.path), text.dup.force_encoding(Encoding::UTF_8))
          dsl.dependencies.map do |gem|
            { name: gem.name, version: gem.requirement.to_s, require: gem.autorequire, groups: gem.groups.sort,
              platforms: gem.platforms, source: gem.source.to_s }
          end
        end
      end

      def declaration(gem, groups:, version: nil, unrequired: false, **)
        { name: gem, version: Gem::Requirement.new(version).to_s, require: ([] if unrequired), groups: groups.sort,
          platforms: [], source: '' }
      end
    end
  end
end
