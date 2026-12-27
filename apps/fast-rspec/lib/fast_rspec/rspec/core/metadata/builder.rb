# frozen_string_literal: true

module RSpec
  module Core
    module Metadata
      # Computes the reserved keys shared by groups and examples.
      class Builder
        # At the start of any line, as upstream: names of examples end up in reports and filters.
        JOINED_TO_MODULE = /^(?:#|::|\.)/

        def self.join_descriptions(parent, child)
          return parent.to_s unless child
          return child.to_s if parent.to_s.empty?

          "#{parent}#{separator(parent, child)}#{child}"
        end

        # "Array#size" and "Array.new", but "Array when empty".
        def self.separator(parent, child)
          ' ' unless parent.is_a?(Module) && JOINED_TO_MODULE.match?(child.to_s)
        end

        # [relative, absolute] by raw path: a file's groups and examples all share one entry.
        def self.paths_for(path)
          regex = Metadata.relative_path_regex
          unless @paths_regex.equal?(regex)
            @paths = {}
            @paths_regex = regex
          end
          @paths[path] ||= begin
            relative = Metadata.relative_path(path)
            [relative.freeze, File.expand_path(relative).freeze].freeze
          end
        end

        def initialize(metadata, user_metadata, index_provider, description_args, block)
          @metadata = metadata
          @user_metadata = user_metadata
          @index_provider = index_provider
          @description_args = description_args
          @block = block
        end

        def build
          @metadata[:block] = @block
          @metadata[:description_args] = @description_args
          @metadata[:description] = Builder.join_descriptions(@description_args[0], @description_args[1])
          @metadata[:full_description] = full_description
          @metadata[:described_class] = described_class
          add_location
          @metadata.update(@user_metadata)
        end

        # Raises for keys that the framework computes itself.
        def self.check_user_keys(user_metadata)
          key = user_metadata.each_key.find { |candidate| RESERVED_KEYS.include?(candidate) }
          raise reserved_key_message(key) if key
        end

        def self.reserved_key_message(key)
          <<~MESSAGE
            #{'*' * 50}
            :#{key} is not allowed

            RSpec reserves some hash keys for its own internal use,
            including :#{key}, which is used on:

              #{CallerFilter.first_non_rspec_line}.

            Here are all of RSpec's reserved hash keys:

              #{RESERVED_KEYS.join("\n  ")}
            #{'*' * 50}
          MESSAGE
        end
        private_class_method :reserved_key_message

        private

        def index_in(file) = @index_provider.next_runnable_index_for(file)

        def add_location
          path, line = location
          relative, absolute = Builder.paths_for(path)
          @metadata[:file_path] = relative
          @metadata[:line_number] = line.to_i
          @metadata[:location] = "#{relative}:#{line}"
          @metadata[:absolute_file_path] = absolute
          @metadata[:rerun_file_path] ||= relative
          @metadata[:scoped_id] = scoped_id(absolute)
        end

        def location
          backtrace = @user_metadata.delete(:caller) if @user_metadata.key?(:caller)
          return @block.source_location if !backtrace && @block

          backtrace ||= caller
          outside = backtrace.find do |line|
            !RSpec::CallerFilter::LIB_REGEX.match?(line) && !BacktraceFormatter::OWN_CODE.match?(line)
          end
          (outside || backtrace.first).match(CALLER_LINE).captures
        end

        def scoped_id(file)
          index = index_in(file)
          parent = @metadata[:scoped_id]
          parent ? "#{parent}:#{index}" : index.to_s
        end
      end

      # The hash of an example. `index` is its position in the group.
      class ExampleHash < Builder
        def self.create(group_metadata, user_metadata, index, description, block)
          metadata = group_metadata.dup
          # Group hashes answer deprecated keys through their default proc; the copy that
          # examples expose as :example_group needs one that resolves to the *parent* group.
          group = group_metadata.dup
          group.default_proc = LegacyKeys.example_group_proc
          metadata[:example_group] = group
          metadata.delete(:parent_example_group)

          new(metadata, user_metadata, index, description.nil? ? [] : [description], block).build
        end

        private

        def index_in(_file) = @index_provider

        def described_class
          @metadata[:example_group][:described_class]
        end

        def full_description
          Builder.join_descriptions(@metadata[:example_group][:full_description], @metadata[:description])
        end
      end

      # The hash of an example group.
      class ExampleGroupHash < Builder
        def self.create(parent_group_metadata, user_metadata, index_provider, *args, &block)
          check_user_keys(user_metadata)
          metadata = Hash.new(&LegacyKeys.group_proc)
          if parent_group_metadata
            metadata.update(parent_group_metadata)
            metadata[:parent_example_group] = parent_group_metadata
          end

          new(metadata, user_metadata, index_provider, args, block).build
        end

        private

        def described_class
          candidate = @description_args.first
          return candidate unless candidate.nil? || candidate.is_a?(String)

          @metadata[:parent_example_group]&.fetch(:described_class)
        end

        # With a separator even where one of the two is empty: reports and `-e` know the example by this name.
        def full_description
          parent = @metadata[:parent_example_group]
          return @metadata[:description] unless parent

          separator = Builder.separator(parent[:description_args].last, @description_args.first)
          "#{parent[:full_description]}#{separator}#{@metadata[:description]}"
        end
      end
    end
  end
end
