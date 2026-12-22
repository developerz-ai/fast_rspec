# frozen_string_literal: true

require_relative 'util/text'
require_relative 'util/nested_matchers'
require_relative 'util/uri'
require_relative 'util/query_mapper'
require_relative 'util/headers'
require_relative 'util/content_type'
require_relative 'util/hash_counter'
require_relative 'util/hashes'
require_relative 'util/upload_body'

module WebMock
  module Util
    # Only a stub with a structured body needs a parser.
    module Parsers
      class ParseError < StandardError; end

      autoload :JSON, 'fast_rspec/batteries/webmock/util/parsers/json'
      autoload :XML,  'fast_rspec/batteries/webmock/util/parsers/xml'
    end

    autoload :URITemplate, 'fast_rspec/batteries/webmock/util/uri_template'
  end
end
