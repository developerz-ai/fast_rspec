# frozen_string_literal: true

require 'tmpdir'
require 'fast_rspec/batteries/vcr'
require_relative '../webmock/support'

# VCR on WebMock with cassettes in a temporary directory, all reset afterwards.
module VCRTestSupport
  include WebMockTestSupport

  def with_vcr(options = {})
    Dir.mktmpdir do |dir|
      with_webmock do
        VCR.send(:initialize_ivars)
        VCR.configure do |config|
          config.cassette_library_dir = dir
          config.default_cassette_options = options
        end
        yield dir
      end
    end
  ensure
    VCR.send(:initialize_ivars)
  end

  def interaction(url, body: 'body', recorded_at: Time.now)
    VCR::HTTPInteraction.new(VCR::Request.new(:get, url, nil, {}),
                             VCR::Response.new(VCR::ResponseStatus.new(200, 'OK'), {}, body, nil), recorded_at)
  end

  def record(name, *urls, **)
    VCR.use_cassette(name, **) { urls.each { |url| VCR.record_http_interaction(interaction(url)) } }
  end

  def recorded_uris(dir, name)
    YAML.load_file("#{dir}/#{name}.yml")['http_interactions'].map { |hash| hash['request']['uri'] }
  end
end
