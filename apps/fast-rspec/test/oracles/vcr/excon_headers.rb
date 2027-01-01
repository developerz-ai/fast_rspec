# frozen_string_literal: true

require 'spec_helper'

# The pinned suite predates Excon's decompression middleware adding this header.
# Keep exact header matching, including the headers supplied by each example.
module ExconOracleHeaders
  def normalize_request_headers(headers)
    super.merge('Accept-Encoding' => ['deflate, gzip'])
  end
end

HTTP_LIBRARY_ADAPTERS.fetch('excon').prepend(ExconOracleHeaders)
