# frozen_string_literal: true

module VCR
  module RSpec
    # `vcr: true`, `vcr: 'name'` and `vcr: { cassette_name: …, record: … }` on examples and groups.
    module Metadata
      module_function

      # The descriptions of the example and the groups around it, as a path.
      def vcr_cassette_name_for(metadata)
        description = metadata[:description]
        description = metadata[:scoped_id] if description.empty?
        group = metadata.fetch(:example_group) { metadata[:parent_example_group] }
        group ? "#{vcr_cassette_name_for(group)}/#{description}" : description
      end

      def configure!
        ::RSpec.configure do |config|
          tagged = { vcr: ->(value) { !!value } }
          config.before(:each, tagged) { |example| Metadata.insert_cassette_for(example) }
          config.after(:each, tagged) do |example|
            VCR.eject_cassette(skip_no_unused_interactions_assertion: !example.exception.nil?)
          end
        end
      end

      def insert_cassette_for(example)
        vcr = example.metadata[:vcr]
        options = vcr.is_a?(Hash) ? vcr.dup : {}
        name = vcr.is_a?(String) ? vcr.dup : options.delete(:cassette_name)
        VCR.insert_cassette(name || vcr_cassette_name_for(example.metadata), options)
      end
    end
  end
end
