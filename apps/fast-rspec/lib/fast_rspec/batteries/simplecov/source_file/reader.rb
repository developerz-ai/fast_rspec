# frozen_string_literal: true

module SimpleCov
  class SourceFile
    # Reads Ruby source the way Ruby does: UTF-8 unless a magic comment says otherwise.
    module Reader
      MAGIC_COMMENT = /\A#\s*(?:-\*-)?\s*(?:en)?coding:\s*(\S+)\s*(?:-\*-)?\s*\z/n

      module_function

      def read(path)
        source = File.binread(path)
        encoding = declared_encoding(source)
        if encoding == Encoding::UTF_8
          lines = source.force_encoding(encoding).lines
          return source.valid_encoding? ? lines : lines.map(&:scrub)
        end

        # Split first: replacing bytes must not move a line break.
        source.force_encoding(encoding).lines.map do |line|
          line.encode(Encoding::UTF_8, invalid: :replace, undef: :replace)
        end
      end

      # The comment may only follow a shebang.
      def declared_encoding(source)
        first, second = source.each_line.first(2)
        name = (first&.start_with?('#!') ? second : first)&.[](MAGIC_COMMENT, 1)
        name ? Encoding.find(name) : Encoding::UTF_8
      rescue ArgumentError
        Encoding::UTF_8 # Ruby could not have loaded a file naming an unknown encoding
      end
    end
  end
end
