# frozen_string_literal: true

module FastRspec
  class Doctor
    class Gemspec < Manifest
      CALL = 'add_development_dependency'

      # Whether it asks for a Ruby, and is content with one older than we need.
      def for_older_rubies?
        wanted = specification(@source.text).required_ruby_version
        wanted != Gem::Requirement.default && wanted.satisfied_by?(Gem::Version.new('3.1.99'))
      end

      private

      def read(text)
        specification(text).dependencies.map do |gem|
          { name: gem.name, version: gem.requirement.to_s, type: gem.type }
        end
      end

      def specification(text)
        path = @source.path
        code = text.dup.force_encoding(Encoding::UTF_8)
        # As Bundler does, which has done so with the text that is in the file.
        ::Bundler::SharedHelpers.chdir(File.dirname(path)) { eval(code, TOPLEVEL_BINDING.dup, path, 1) } # rubocop:disable Security/Eval
      end

      def declaration(gem, version: nil, **)
        { name: gem, version: Gem::Requirement.new(version).to_s, type: :development }
      end
    end
  end
end
