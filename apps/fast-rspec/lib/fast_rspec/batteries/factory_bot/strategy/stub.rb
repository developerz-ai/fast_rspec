# frozen_string_literal: true

module FactoryBot
  module Strategy
    # An instance that looks persisted and refuses to touch the database.
    class Stub
      # Extended onto stubbed instances.
      module Persistence
        DISABLED_METHODS = %i[
          connection decrement! delete destroy destroy! increment! reload save save! toggle! touch update update!
          update_attribute update_attributes update_attributes! update_column update_columns
        ].freeze

        def persisted? = true
        def new_record? = false
        def destroyed? = false

        DISABLED_METHODS.each do |name|
          define_method(name) do |*args|
            raise 'stubbed models are not allowed to access the database - ' \
                  "#{self.class}##{name}(#{args.join(',')})"
          end
        end
      end

      @next_id = 1000
      @id_lock = Mutex.new

      class << self
        def next_id=(id)
          @id_lock.synchronize { @next_id = id }
        end

        def next_id = @id_lock.synchronize { @next_id += 1 }
      end

      def association(runner) = runner.run(:build_stubbed)

      def result(evaluation)
        instance = evaluation.object
        assign_id(instance)
        instance.extend(Persistence)
        assign_timestamps(instance)
        instance.clear_changes_information if instance.respond_to?(:clear_changes_information)
        evaluation.notify(:after_stub, instance)
        instance
      end

      def to_sym = :stub

      private

      def assign_id(instance)
        return unless instance.respond_to?(:id=)
        return if instance.class.respond_to?(:primary_key) && !instance.class.primary_key

        instance.id ||= uuid_key?(instance) ? uuid : Stub.next_id
      end

      def uuid_key?(instance)
        return false unless instance.respond_to?(:column_for_attribute)

        column = instance.column_for_attribute(instance.class.primary_key)
        column.respond_to?(:sql_type) && column.sql_type == 'uuid'
      end

      def uuid
        require 'securerandom'
        SecureRandom.uuid
      end

      def assign_timestamps(instance)
        now = Time.respond_to?(:current) ? Time.current : Time.now
        instance.created_at = now if missing?(instance, :created_at, :created_at=)
        instance.updated_at = now if missing?(instance, :updated_at, :updated_at=)
      end

      def missing?(instance, reader, writer)
        return false unless instance.respond_to?(reader) && instance.respond_to?(writer)

        value = instance.public_send(reader)
        !value || value == ''
      end
    end
  end
end
