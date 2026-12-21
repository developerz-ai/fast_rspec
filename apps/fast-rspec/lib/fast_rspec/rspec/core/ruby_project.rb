# frozen_string_literal: true

module RSpec
  module Core
    # Finds the project a spec run belongs to: the closest ancestor holding a spec directory.
    module RubyProject
      module_function

      def add_to_load_path(*dirs)
        dirs.each { |dir| add_dir_to_load_path(File.join(root, dir)) }
      end

      def add_dir_to_load_path(dir)
        $LOAD_PATH.unshift(dir) unless $LOAD_PATH.include?(dir)
      end

      def root
        @root ||= determine_root
      end

      def determine_root
        find_first_parent_containing('spec') || '.'
      end

      def find_first_parent_containing(dir)
        ascend_until { |path| File.exist?(File.join(path, dir)) }
      end

      def ascend_until(&)
        segments = File.expand_path('.').squeeze('/').split(%r{(?<!\\)/}) # an escaped slash is part of a name
        segments.size.downto(1).lazy.map { |size| size == 1 ? '/' : segments.first(size).join('/') }.find(&)
      end
    end
  end
end
