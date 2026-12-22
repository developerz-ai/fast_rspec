# frozen_string_literal: true

require_relative 'registry'

module VCR
  class Cassette
    class Persisters < Registry
      KIND = 'persister'
      BUILT_IN = { file_system: :FileSystem }.freeze

      autoload :FileSystem, 'fast_rspec/batteries/vcr/file_system'
    end
  end
end
