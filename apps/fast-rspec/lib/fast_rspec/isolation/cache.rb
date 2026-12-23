# frozen_string_literal: true

require 'fileutils'

module FastRspec
  module Isolation
    # Active Support's stores on disk, among them `Rails.cache` of an app that says nothing about it,
    # and on memcached: workers would read what others wrote about records with the same id, and
    # `clear` would be for all of them. Threads go on sharing a store, as they share the object.
    module Cache
      KINDS = %i[FileStore MemCacheStore].freeze

      # Memcached can only be cleared as a whole. So stores go on under another prefix when one on the
      # same servers is cleared, and memcached drops the entries nobody asks for any more when it needs
      # the room.
      module Namespace
        # The prefix that a worker's stores on the same servers have in common.
        Shared = Struct.new(:token, :cleared) do
          def clear = self.cleared += 1
          def to_s = "fast_rspec:#{token}:#{cleared}"
        end

        def self.isolate(stores)
          stores.group_by { |store| servers(store) }.each_value do |group|
            shared = Shared.new(Isolation.token, 0)
            group.each { |store| store.extend(self).instance_variable_set(:@fast_rspec_shared, shared) }
          end
        end

        # As Dalli knows them; nil for another client. Stores say so themselves only when connected.
        def self.servers(store)
          store.instance_variable_get(:@data)&.with { |client| client.instance_variable_get(:@normalized_servers) }
        end
        private_class_method :servers

        def clear(_options = nil)
          @fast_rspec_shared.clear
          true
        end

        private

        def namespace_key(...) = "#{@fast_rspec_shared}:#{super}"
      end

      # What was in a directory before there were workers: written while the suite loaded, or by an
      # earlier run. A serial run finds it, so a worker does, as long as it has not deleted it. It is
      # read where it is, for the cache of a developer may be large. Shared by the stores of a
      # directory, whichever way they name it, and asked with the paths in the worker's own.
      class Early
        # As the store names the directories that its entries are in.
        DIRECTORIES = '[0-9A-F]' * 3

        def initialize(original, own)
          @original = original
          @own = own
          @deleted = {}
          # Goes with everything else when a test clears the store or removes its directory. Stores
          # look for entries in it, but not for directories.
          @untouched = File.join(own, 'fast_rspec-early')
          FileUtils.mkdir_p(@untouched) if directories.any?
        end

        # Where the entry is that a store looks for here, if there is one.
        def find(path)
          name = name(path)
          return if @deleted.key?(name) || !File.directory?(@untouched)

          early = File.join(@original, name)
          early if File.file?(early)
        end

        # Whether there was one.
        def delete(path)
          return false unless find(path)

          @deleted[name(path)] = true
        end

        def directories = Dir.glob(DIRECTORIES, base: @original).map { |name| File.join(@original, name) }

        # Where a store with this directory would have its own.
        def own_path(directory, early) = File.join(directory, early.delete_prefix(@original))

        private

        def name(path) = File.expand_path(path).delete_prefix(@own)
      end

      # A store on disk that has a directory of its own, and finds early entries as well.
      module Directory
        def self.isolate(store, own, early)
          store.instance_exec do
            @cache_path = own
            @fast_rspec_early = early
          end
          store.extend(self)
        end

        private

        def read_serialized_entry(path, **options)
          super || @fast_rspec_early.find(path)&.then { |early| super(early, **options) }
        end

        def write_serialized_entry(path, payload, **options)
          return false if options[:unless_exist] && @fast_rspec_early.find(path)

          super
        end

        def delete_entry(path, **options)
          early = @fast_rspec_early.delete(path)
          super || early
        end

        # For `delete_matched` and `cleanup`. Calls itself for the directories in a directory.
        def search_dir(directory)
          super
          return unless directory == cache_path

          @fast_rspec_early.directories.each do |early|
            super(early) do |entry|
              path = @fast_rspec_early.own_path(directory, entry)
              yield path if !File.exist?(path) && @fast_rspec_early.find(path)
            end
          end
        end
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
          @stores.reject! { |store| on_disk?(store) && unchangeable?(store.cache_path) }
          @directories = @stores.filter_map { |store| File.expand_path(store.cache_path) if on_disk?(store) }.uniq
        end

        def boot(id)
          return if @stores.empty?

          lost(id) # the worker before it with this number may have been killed
          Isolation.after_exit_handlers { lost(id) }
          early = @directories.to_h { |path| [path, Early.new(path, directory(path, id))] }
          on_disk, on_servers = @stores.partition { |store| on_disk?(store) }
          Namespace.isolate(on_servers)
          on_disk.each do |store|
            path = store.cache_path
            Directory.isolate(store, directory(path, id), early.fetch(File.expand_path(path)))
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

        def on_disk?(store) = store.respond_to?(:cache_path)

        # There is nothing in it to keep apart, and no making a directory in it.
        def unchangeable?(path) = File.exist?(path) && !File.writable?(path)

        def directory(path, id) = File.join(path, "fast_rspec-#{@run}-w#{id}")
      end
    end
  end
end
