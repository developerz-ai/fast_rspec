# frozen_string_literal: true

module RSpec
  module Rails
    %i[Rails Controller Request Helper View Mailer Routing Model Job Feature System Channel Mailbox].each do |type|
      autoload :"#{type}ExampleGroup", File.expand_path("example/#{type.downcase}_example_group.rb", __dir__)
    end
  end
end

# `RSpec.feature` and `scenario`, which capybara/rspec defines once more with a few variations.
RSpec.configure do |config|
  missing = {}
  unless FastRspec::Detect.gem?('capybara')
    missing[:skip] = 'Feature specs require the Capybara (https://github.com/teamcapybara/capybara) gem, ' \
                     'version 2.13.0 or later.'
  end
  config.alias_example_group_to :feature, capybara_feature: true, type: :feature, **missing
  config.alias_example_to :scenario
  config.alias_example_to :xscenario, skip: 'Temporarily skipped with xscenario'
end
