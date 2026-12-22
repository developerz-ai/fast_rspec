# frozen_string_literal: true

module FactoryBot
  # Addresses of a sequence, trait or factory: `factory/trait/sequence`, one per alias.
  class UriManager
    attr_reader :endpoints, :paths, :uri_list

    def self.build_uri(*parts)
      parts = parts.flatten
      return if parts.empty?

      parts.join('/').gsub(%r{\A/+|/+\z}, '').tr(' ', '_').to_sym
    end

    def initialize(*endpoints, paths: [])
      raise ArgumentError, 'wrong number of arguments (given 0, expected 1+)' if endpoints.empty?

      @endpoints = endpoints.flatten
      @paths = Array(paths).flatten
      prefixes = @paths.empty? ? [[]] : @paths
      @uri_list = @endpoints.product(prefixes).map { |endpoint, path| build_uri(path, endpoint) }
    end

    def build_uri(...) = self.class.build_uri(...)
    def to_a = @uri_list.dup
    def include?(uri) = @uri_list.include?(uri)
    def first = @uri_list.first
    def size = @uri_list.size
    def any? = @uri_list.any?
    def empty? = @uri_list.empty?
  end
end
