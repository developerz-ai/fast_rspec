# frozen_string_literal: true

module FastRspec
  # Where projects share a gem directory, one that knows nothing of us can get our files. Without Bundler, RubyGems
  # answers a `require` that nothing on the load path can serve with the first gem installed, by name, that has such a
  # file, and `fast_rspec` comes before `minitest`, `rspec-core`, `simplecov`, `vcr` and `webmock`.
  #
  # So without Bundler those files in lib/compat with which a process begins ask here before they do anything. The
  # process has not asked for us if RubyGems has made us available for this very file: the attempt that failed without
  # us is still being rescued then. After `gem 'fast_rspec'`, `require 'fast_rspec'` or with a command of ours, the
  # first attempt finds the file.
  module Upstream
    # One gem for each library: where it is installed, the library is.
    LIBRARIES = %w[database_cleaner-core factory_bot faker minitest rspec-core simplecov vcr webmock].freeze
    private_constant :LIBRARIES

    class << self
      # Whether upstream's file has been loaded in place of ours, for a process that never asked for us. If upstream has
      # no such file, the process gets the LoadError that it would get without us. Ours is for where nothing of
      # upstream's library is installed.
      def goes_first?(file)
        return false if defined?(::Bundler) # which has only what the project names
        return false unless serving_unasked? || (picked_by_rubygems?(file) && rubygems_as_known?)

        feature = file.rpartition('/lib/compat/').last.delete_suffix('.rb')
        library = LIBRARIES.find { |gem| feature.start_with?(gem[/\A[^-]+/]) }
        return serve if begun?(library)

        spec = elsewhere(feature)
        spec || Gem::Specification.stubs_for(library).any? ? hand_over(feature, spec) : serve
      end

      # `require 'fast_rspec'` after all, in a process that has some of our files already.
      def asked!
        return unless serving_unasked?

        gem 'fast_rspec'
        FastRspec.shadow_upstream!
      end

      private

      def picked_by_rubygems?(file)
        error = $! # rubocop:disable Style/SpecialGlobalVars -- `English` would be one more file for every process
        error.is_a?(LoadError) && Gem.loaded_specs.key?('fast_rspec') &&
          file.end_with?("/lib/compat/#{error.path.to_s.delete_suffix('.rb')}.rb")
      end

      # Not all that is used here is documented. Where something is missing or different, nothing is touched, and the
      # process runs on ours.
      def rubygems_as_known?
        specs = Gem.loaded_specs
        specs.equal?(Gem.loaded_specs) && !specs.frozen? && has?(self, :gem_original_require) &&
          has?(Gem::Specification, :stubs, :stubs_for) &&
          has?(Gem::Specification.stubs.first, :name, :contains_requirable_file?, :to_spec) &&
          has?(specs['fast_rspec'], :activated=, :full_require_paths, :has_conflicts?) &&
          counted.is_a?(Integer) && counted >= specs['fast_rspec'].full_require_paths.size
      end

      def has?(object, *methods) = methods.all? { |name| object.respond_to?(name, true) }

      # The directories that RubyGems has added. By their number it knows those of `ruby -I`, which come before.
      def counted = Gem.instance_variable_get(:@activated_gem_paths)

      # From the first of our files on they stay on the load path, behind everything else.
      def serving_unasked? = @serving && !defined?(::Bundler) && !Gem.loaded_specs.key?('fast_rspec')

      # Aside before anything of ours is loaded: upstream.rb starts the process over where the gem is active.
      def serve
        @serving = true
        step_behind
        require_relative '../base' # which puts us ahead of everything, once
        step_behind
        false
      end

      def step_behind
        step_aside
        $LOAD_PATH.push(*directories)
      end

      # RubyGems' own `require` would find us again.
      def hand_over(feature, spec)
        step_aside
        spec&.activate
        gem_original_require(spec ? path_of(feature, spec) : feature)
        true
      ensure
        step_behind if serving_unasked?
      end

      # What is loaded of ours may need more of it while upstream's code runs. With us back on the load path, Ruby would
      # take the feature for the file of ours that is just being loaded, but not a whole path.
      def path_of(feature, spec)
        return feature unless serving_unasked?

        $LOAD_PATH.push(*directories)
        directory = spec.full_require_paths.find { |path| File.file?("#{path}/#{feature}.rb") }
        directory ? "#{directory}/#{feature}" : feature
      end

      # A library is never half ours: with rspec/core from us, rspec/mocks is, too.
      def begun?(library)
        $LOADED_FEATURES.any? { |path| path.match?(%r{/lib/fast_rspec/(?:batteries/)?#{library[/\A[^-]+/]}[/.]}) }
      end

      # As if RubyGems had not found us.
      def step_aside
        spec = Gem.loaded_specs.delete('fast_rspec')
        if spec
          spec.activated = false
          @directories = directories | spec.full_require_paths
          Gem.instance_variable_set(:@activated_gem_paths, counted - spec.full_require_paths.size)
        end
        $LOAD_PATH.reject! { |directory| directories.include?(directory) }
      end

      def directories = @directories ||= [File.expand_path('../../compat', __dir__), File.expand_path('../..', __dir__)]

      # The gem that RubyGems would have taken without us.
      def elsewhere(feature)
        Gem::Specification.stubs.find do |stub|
          next if stub.name == 'fast_rspec' || Gem.loaded_specs.key?(stub.name)

          stub.contains_requirable_file?(feature) && stub.to_spec&.has_conflicts? == false
        end&.to_spec
      end
    end
  end
end
