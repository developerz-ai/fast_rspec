# frozen_string_literal: true

module VCR
  # `VCR.cucumber_tags { |t| t.tag '@localhost_request' }`: a cassette around each tagged scenario.
  class CucumberTags
    @tags = []

    class << self
      def tags = @tags.dup

      def add_tag(tag) = @tags << tag
    end

    def initialize(main_object)
      @main_object = main_object
    end

    def tags(*tag_names)
      options = tag_names.last.is_a?(Hash) ? tag_names.pop : {}
      tag_names.each do |name|
        name = "@#{name.to_s.delete_prefix('@')}"
        cassette_around(name, options)
        self.class.add_tag(name)
      end
    end
    alias tag tags

    private

    def cassette_around(tag_name, options)
      cassette_options = options.except(:use_scenario_name)
      @main_object.Before(tag_name) do |scenario|
        name = if options[:use_scenario_name] then ScenarioName.new(scenario).to_s
               else "cucumber_tags/#{tag_name.delete_prefix('@')}"
               end
        VCR.insert_cassette(name, cassette_options.dup)
      end
      @main_object.After(tag_name) do |scenario|
        VCR.eject_cassette(skip_no_unused_interactions_assertion: scenario.failed?)
      end
    end

    # "Feature/Scenario", as far as each generation of Cucumber lets us know them.
    class ScenarioName
      def initialize(scenario)
        @scenario = scenario
      end

      def to_s = parts.join('/')

      private

      def parts
        if @scenario.respond_to?(:outline?) && @scenario.outline? then described_parts
        elsif @scenario.respond_to?(:scenario_outline)
          outline = @scenario.scenario_outline
          [first_line(outline.feature), outline.name, first_line(@scenario)]
        elsif @scenario.respond_to?(:feature) then [first_line(@scenario.feature), first_line(@scenario)]
        else located_parts
        end
      end

      def first_line(named) = named.name.split("\n").first

      # Cucumber 4 and later know the file, not the feature.
      def located_parts
        location = @scenario.location
        lines = location.lines
        parts = [File.basename(location.file).split('.').first, first_line(@scenario)]
        parts << "Example at line #{lines.max}" unless lines.min == lines.max
        parts
      end

      # Cucumber 2 describes a scenario outline by calling back.
      def described_parts
        @described = []
        @scenario.describe_source_to(self)
        @described
      end

      public

      def feature(feature)
        @described.unshift(feature.name)
        self
      end
      alias scenario_outline feature

      def scenario(*) = self
      alias examples_table scenario

      def examples_table_row(row)
        @described.unshift("| #{row.values.join(' | ')} |")
        self
      end
    end
  end
end
