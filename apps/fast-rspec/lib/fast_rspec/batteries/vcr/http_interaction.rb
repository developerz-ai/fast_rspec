# frozen_string_literal: true

require 'delegate'
require 'time'

module VCR
  class HTTPInteraction < Struct.new(:request, :response, :recorded_at)
    def self.from_hash(hash)
      new(Request.from_hash(hash.fetch('request', {})), Response.from_hash(hash.fetch('response', {})),
          Time.httpdate(hash.fetch('recorded_at')))
    end

    def initialize(*)
      super
      self.recorded_at ||= Time.now
    end

    def to_hash
      { 'request' => request.to_hash, 'response' => response.to_hash, 'recorded_at' => recorded_at.httpdate }
    end

    def hook_aware = HookAware.new(self)

    # What before_record and before_playback hooks receive.
    class HookAware < DelegateClass(HTTPInteraction)
      def initialize(http_interaction)
        @ignored = false
        super
      end

      def ignore!
        @ignored = true
      end

      def ignored? = @ignored

      # Replaces the text everywhere: URI, bodies, header names and values.
      def filter!(text, replacement_text)
        text = text.to_s
        replacement_text = replacement_text.to_s
        return self if text.empty? || replacement_text.empty?

        filter(self, text, replacement_text)
        self
      end

      private

      # Gives the object, or another string for a string: that may be frozen, or in use elsewhere.
      def filter(object, text, replacement_text)
        return object.include?(text) ? object.gsub(text, replacement_text) : object if object.respond_to?(:gsub)

        if object.is_a?(Array)
          object.map! { |element| filter(element, text, replacement_text) }
        elsif object.respond_to?(:each_pair)
          object.each_pair { |name, value| object[name] = filter(value, text, replacement_text) }
          filter_keys(object, text, replacement_text) if object.is_a?(Hash)
        end
        object
      end

      def filter_keys(hash, text, replacement_text)
        hash.keys.each do |key|
          new_key = filter(key, text, replacement_text)
          hash[new_key] = hash.delete(key) unless key == new_key
        end
      end
    end
  end
end
