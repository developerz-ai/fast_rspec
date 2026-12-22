# frozen_string_literal: true

require 'fileutils'

module FastRspec
  module Isolation
    # Active Support's stores on disk, among them `Rails.cache` of an app that says nothing about it,
    # and on memcached: workers would read what others wrote about records with the same id, and
    # `clear` would be for all of them. Threads go on sharing a store, as they share the object.
    module Cache
      KINDS = %i[FileStore MemCacheStore].freeze

      # Memcached can only be cleared as a whole. So a store that is cleared goes on under another
      # prefix, and memcached drops the entries nobody asks for any more when it needs the room.
      module Namespace
        def self.extended(store)
          store.instance_exec do
            @fast_rspec_prefix = "fast_rspec:#{Isolation.token}"
            @fast_rspec_cleared = 0
          end
        end

        def clear(_options = nil)
          @fast_rspec_cleared += 1
          true
        end

        private

        def namespace_key(...) = "#{@fast_rspec_prefix}:#{@fast_rspec_cleared}:#{super}"
      end

      class << self
        def applies? = Isolation.enabled?(:cache) && kinds.any? && !configured_by_user?

        def configured_by_user?
          ParallelizeSetup.mentions?(/cache_(?:store|path)|\.cache\s*=|FileStore|MemCacheStore/)
        end

        # Those that a worker makes by itself later on are not known.
        def prepare
          @run = Isolation.token
          forking = FastRspec.configuration.pool == :fork
          @stores = forking ? kinds.flat_map { |kind| ObjectSpace.each_object(kind).to_a } : []
          @directories = @stores.filter_map { |store| store.cache_path if store.respond_to?(:cache_path) }.uniq
        end

        def boot(id)
          return if @stores.empty?

          lost(id) # the worker before it with this number may have been killed
          Isolation.after_exit_handlers { lost(id) }
          @stores.each do |store|
            next store.extend(Namespace) unless store.respond_to?(:cache_path)

            store.instance_variable_set(:@cache_path, directory(store.cache_path, id))
          end
        end

        def release(_id) = nil

        # In the parent as well, for a worker that could not do it.
        def lost(id) = @directories.each { |path| FileUtils.rm_rf(directory(path, id)) }

        private

        # The kinds that this process has loaded.
        def kinds
          return [] unless defined?(::ActiveSupport::Cache::Store)

          KINDS.reject { |name| ::ActiveSupport::Cache.autoload?(name) }.map { |name| ::ActiveSupport::Cache.const_get(name) }
        end

        def directory(path, id) = File.join(path, "fast_rspec-#{@run}-w#{id}")
      end
    end
  end
end
