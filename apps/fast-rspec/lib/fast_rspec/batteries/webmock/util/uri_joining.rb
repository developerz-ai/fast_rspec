# frozen_string_literal: true

module WebMock
  module Util
    # Relative references: `uri + 'other/path'`.
    module URIJoining
      SITE = %i[scheme user password host port].freeze

      # Where a reference found at this URI leads: RFC 3986, section 5.2.
      def join(reference)
        return dup if reference.to_s.empty?

        joined = self.class.parse(reference)
        inherited = inherited_by(joined)
        unless inherited.include?(:path)
          joined.path = "#{directory}#{joined.path}" if inherited == SITE && !joined.path.start_with?('/')
          joined.path = joined.path_without_dot_segments
        end
        inherited.each { |name| joined.public_send(:"#{name}=", public_send(name).dup) }
        joined
      end
      alias + join

      private

      # The components that a reference leaves to the URI it is relative to.
      def inherited_by(reference)
        if reference.scheme then []
        elsif reference.host then %i[scheme]
        elsif !reference.path.empty? then SITE
        elsif reference.query then [*SITE, :path]
        else [*SITE, :path, :query]
        end
      end

      def directory = host && path.empty? ? '/' : path[%r{\A.*/}m]
    end
  end
end
