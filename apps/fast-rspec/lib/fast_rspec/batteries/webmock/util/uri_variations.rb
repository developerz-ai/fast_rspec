# frozen_string_literal: true

module WebMock
  module Util
    # A Regexp or template stub is matched as text, and people write that text in many ways: with
    # or without scheme, default port, trailing slash and percent-encoding. So it is tried
    # against every way to write the same URI.
    module URIVariations
      def variations_of_uri_as_strings(uri, only_with_scheme: false)
        normalized = normalize_uri(uri.dup)
        uris = [normalized]
        uris.push(normalized.omit(:path)) if normalized.path == '/'
        uris.concat(without_default_port(uris))
        strings = uris.flat_map { |variation| [variation.to_s, Percent.decode(variation.to_s)] }
        strings.concat(strings.map { |string| string.delete_prefix('http://') }) if schemeless?(normalized,
                                                                                                only_with_scheme)
        # Bytes: the decoded form of a request URI need not be valid in any encoding.
        strings.map(&:b).uniq
      end

      # `{?q}` expands to a value with everything encoded that can be, which is not how a URI is
      # normalized: "env%3Aproduction" and "env:production" are the same there.
      def variations_with_encoded_query(uri)
        return [] unless uri.query

        normalized = normalize_uri(uri.dup)
        query = normalized.query.to_s.split('&').map do |pair|
          pair.split('=', 2).map { |part| Percent.encode(Percent.decode(part)) }.join('=')
        end.join('&')
        [normalized, *without_default_port([normalized])].flat_map do |variation|
          paths = variation.path == '/' ? ['/', ''] : [variation.path]
          paths.map { |path| "#{variation.site}#{path}?#{query}" }
        end
      end

      private

      def without_default_port(uris) = uris.filter_map { |uri| uri.omit(:port) if uri.port == uri.default_port }

      def schemeless?(uri, only_with_scheme) = uri.scheme == 'http' && !only_with_scheme
    end
  end
end
