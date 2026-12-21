# frozen_string_literal: true

module WebMock
  module Util
    module ContentType
      BODY_FORMATS = {
        'text/xml' => :xml, 'application/xml' => :xml,
        'application/json' => :json, 'text/json' => :json,
        'application/javascript' => :json, 'text/javascript' => :json,
        'text/html' => :html, 'text/plain' => :plain,
        'application/x-yaml' => :yaml, 'text/yaml' => :yaml
      }.freeze

      # RFC 6839 structured syntax suffixes: application/vnd.api+json, image/svg+xml, …
      SUFFIX = %r{\A[^/\s]+/[^/\s]+\+(json|xml)\z}

      module_function

      def media_type(content_type) = content_type.to_s.scrub[/\A[^;]*/].strip.downcase

      def url_encoded?(content_type) = media_type(content_type) == 'application/x-www-form-urlencoded'

      def body_format(content_type)
        type = media_type(content_type)
        BODY_FORMATS[type] || type[SUFFIX, 1]&.to_sym
      end
    end
  end
end
