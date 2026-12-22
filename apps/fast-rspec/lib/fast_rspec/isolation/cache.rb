# frozen_string_literal: true

require 'fileutils'

module FastRspec
  module Isolation
    # Active Support's file stores, among them `Rails.cache` of an app that says nothing about it:
    # workers would read what others wrote about records with the same id, and `clear` would be for
    # all of them. Threads go on sharing a store, as they share the object.
    module Cache
      class << self
        def applies? = Isolation.enabled?(:cache) && file_store? && !configured_by_user?

        def configured_by_user? = ParallelizeSetup.mentions?(/cache_(?:store|path)|\.cache\s*=|FileStore/)

        # Those that a worker makes by itself later on are not known.
        def prepare
          forking = FastRspec.configuration.pool == :fork
          @stores = forking ? ObjectSpace.each_object(::ActiveSupport::Cache::FileStore).to_a : []
        end

        def boot(id)
          @stores.each do |store|
            store.instance_variable_set(:@cache_path, File.join(store.cache_path, "fast_rspec-#{Process.pid}-w#{id}"))
          end
        end

        def release(_id) = @stores.each { |store| FileUtils.rm_rf(store.cache_path) }

        private

        def file_store?
          defined?(::ActiveSupport::Cache::Store) && !::ActiveSupport::Cache.autoload?(:FileStore) ? true : false
        end
      end
    end
  end
end
