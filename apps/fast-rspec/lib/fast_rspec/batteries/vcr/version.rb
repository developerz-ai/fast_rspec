# frozen_string_literal: true

module VCR
  extend self # rubocop:disable Style/ModuleFunction -- the module has private methods too

  # Upstream's release this follows; cassettes name it as their recorder.
  VERSION_STRING = (+'6.4.0').tap do |version|
    def version.parts = split('.').map(&:to_i)
    def version.major = parts[0]
    def version.minor = parts[1]
    def version.patch = parts[2]
  end.freeze
  private_constant :VERSION_STRING

  def version = VERSION_STRING
end
