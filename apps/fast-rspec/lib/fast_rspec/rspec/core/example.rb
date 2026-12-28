# frozen_string_literal: true

module RSpec
  module Core
    # One `it` block.
    class Example
      autoload :Procsy, 'fast_rspec/rspec/core/example/procsy'

      attr_reader :exception, :example_group_instance, :reporter
      attr_accessor :clock

      # Splits "path/spec.rb[1:2,1:3]" into its path and its ids.
      def self.parse_id(id)
        id.match(/\A(.*?)(?:\[([\d\s:,]+)\])?\z/).captures
      end

      def initialize(example_group_class, description, user_metadata, example_block = nil)
        @example_group_class = example_group_class
        @example_block = example_block
        @description_argument = description
        @user_metadata = user_metadata
        Metadata::Builder.check_user_keys(user_metadata) unless user_metadata.empty?

        example_group_class.examples << self
        @index = example_group_class.next_runnable_index_for(nil)
        @inclusion_backtrace = SharedExampleGroupInclusionStackFrame.current_backtrace
        @example_group_instance = @exception = @metadata = @generated_description = nil
        @clock = Core::Time
        @reporter = NullReporter
        build_metadata_now_or_later
      end

      # What gems put before this class (ci-queue does) may read `@metadata`, which upstream always has.
      def self.prepend(*)
        @prepended_to = true
        super
      end

      # @private
      def self.prepended_to? = @prepended_to ||= false

      # Built on first use: most examples run without anyone looking at theirs.
      def metadata
        @metadata ||= add_generated_description(build_metadata)
      end

      # @private
      # False if the metadata is as defined.
      def metadata_touched? = !(@metadata || @generated_description).nil?

      # @private
      # As it was before anything changed it.
      def rebuilt_metadata = build_metadata

      # @private
      # One of the user's own metadata values, without building the hash for it.
      def tag(key, default = nil)
        source = @metadata || (@user_metadata.key?(key) ? @user_metadata : inherited_metadata)
        source.fetch(key, default)
      end

      # @private
      # False only if the metadata certainly has no such key.
      def tag?(key)
        return @metadata.key?(key) || key == :example_group if @metadata

        @user_metadata.key?(key) || inherited_metadata.key?(key) ||
          Metadata::RESERVED_KEYS.include?(key)
      end

      # In the metadata, as upstream has it, once that is built: whoever runs an example again puts a new one there.
      def execution_result = @metadata ? @metadata[:execution_result] : @execution_result ||= ExecutionResult.new

      def file_path = metadata[:file_path]
      def full_description = metadata[:full_description]
      def pending = tag(:pending)
      def skip = tag(:skip)
      def example_group = @example_group_class
      def pending? = pending ? true : false
      def skipped? = skip ? true : false

      def description
        text = own_description
        text = location_description if text.to_s.empty?
        RSpec.configuration.format_docstrings_block.call(text)
      end

      # @private
      # Nil for any other object that stands in for a name: to ask it for one may run code of the project.
      def given_name
        case @description_argument
        when String, Symbol, Integer then @description_argument
        end
      end

      def inspect
        "#<#{self.class.name} #{description.inspect}>"
      end
      alias to_s inspect

      def inspect_output
        described = "\"#{description}\""
        own_description.empty? ? described : "#{described} (#{location})"
      end

      def location
        return @metadata[:location] if @metadata

        file, line = @example_block.source_location
        "#{Metadata::Builder.paths_for(file).first}:#{line}"
      end

      def id
        return @id ||= Metadata.id_from(@metadata) if @metadata

        group = @example_group_class.own_metadata
        @id ||= "#{group[:rerun_file_path]}[#{group[:scoped_id]}:#{@index}]"
      end

      # Examples from a shared group in another file rerun through the spec file including it.
      def location_rerun_argument
        @location_rerun_argument ||= begin
          loaded = RSpec.configuration.loaded_spec_files
          Metadata.ascending(metadata) do |hash|
            break hash[:location] if loaded.include?(hash[:absolute_file_path])
          end
        end
      end

      # Kept because tools use it.
      def rerun_argument = location_rerun_argument

      # A new example with the same body, e.g. for retrying.
      def duplicate_with(metadata_overrides = {})
        copied = metadata.merge(metadata_overrides).except(*Metadata::RESERVED_KEYS)
        Example.new(example_group, description.clone, copied, metadata[:block])
      end

      # @private
      def update_inherited_metadata(updates)
        metadata.update(updates) { |_key, own_value, _inherited| own_value }
      end

      # @private
      # Takes over what happened when the example ran in a worker.
      def restore_result(result, metadata_changes = {})
        metadata.update(metadata_changes) unless metadata_changes.empty?
        @execution_result = result
        @metadata[:execution_result] = result if @metadata
        @exception = result.exception
      end

      # @private
      # As if it had not run. `metadata` is what it had then, nil if that was as defined.
      def forget_run(metadata)
        @metadata = metadata
        @generated_description = nil unless metadata
        restore_result(ExecutionResult.new)
      end

      # Evaluates a block in the scope of the running example.
      def instance_exec(...)
        @example_group_instance.instance_exec(...)
      end

      private

      # Empty for an example that is to be named after its matcher.
      def own_description
        (@metadata ? @metadata[:description] : @generated_description || @description_argument).to_s
      end

      def add_generated_description(metadata)
        return metadata unless @generated_description

        metadata[:description] = @generated_description
        metadata[:full_description] += @generated_description
        metadata
      end

      def inherited_metadata = @example_group_class.inheritable_metadata(@index)

      # Derived metadata has to be applied as configured now, and without a block the caller
      # is the only source of the location.
      def build_metadata_now_or_later
        if @example_block.nil? || @user_metadata.key?(:caller) || Example.prepended_to? ||
           RSpec.configuration.derived_metadata_for?(self)
          @metadata = build_metadata
          RSpec.configuration.apply_derived_metadata_to(@metadata)
        else
          # An example may change the directory, or stub `File.expand_path`, before it asks.
          Metadata::Builder.paths_for(@example_block.source_location.first)
          @example_group_class.defer_metadata_of(self)
        end
      end

      def build_metadata
        hash = Metadata::ExampleHash.create(inherited_metadata, @user_metadata, @index,
                                            @description_argument, @example_block)
        hash[:execution_result] = execution_result
        hash[:shared_group_inclusion_backtrace] = @inclusion_backtrace
        hash[:last_run_status] = RSpec.configuration.last_run_statuses[Metadata.id_from(hash)]
        hash
      end
    end
  end
end

require_relative 'execution_result'
require_relative 'example/running'
require_relative 'example/suite_hook_context'
