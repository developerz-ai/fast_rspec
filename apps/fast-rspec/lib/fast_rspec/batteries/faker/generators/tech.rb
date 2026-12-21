# frozen_string_literal: true

module Faker
  class App < Base
    fetches 'app', :name
    parses 'app', :version, :author

    def self.semantic_version(major: 0..9, minor: 0..9, patch: 1..9)
      [major, minor, patch].map { |part| sample(Array(part)) }.join('.')
    end
  end

  class Computer < Base
    fetches 'computer', :platform, :type

    class << self
      def os(platform: self.platform)
        platform = self.platform unless fetch_all('computer.platform').include?(platform)
        fetch("computer.os.#{platform.downcase}")
      end

      def stack
        platform = self.platform
        "#{platform}, #{fetch("computer.os.#{platform.downcase}")}"
      end
    end
  end

  class Device < Base
    fetches 'device', :manufacturer, :model_name, :platform, :serial

    class << self
      def build_number = rand(1..500)

      def version = rand(1..1000)
    end
  end

  class Drone < Base
    fetches 'drone', :name
    parses 'drone', :weight, :max_ascent_speed, :max_descent_speed, :flight_time, :max_altitude, :max_flight_distance,
           :max_speed, :max_wind_resistance, :max_angular_velocity, :max_tilt_angle, :operating_temperature,
           :battery_capacity, :battery_voltage, :battery_type, :battery_weight, :charging_temperature,
           :max_charging_power, :iso, :max_resolution, :photo_format, :video_format

    class << self
      def shutter_speed_range
        "#{fetch('drone.max_shutter_speed')}-#{min_shutter_speed}"
      end

      def max_shutter_speed = "#{fetch('drone.max_shutter_speed')}#{fetch('drone.shutter_speed_units')}"

      def min_shutter_speed = "#{fetch('drone.min_shutter_speed')}#{fetch('drone.shutter_speed_units')}"
    end
  end

  class ElectricalComponents < Base
    flexible :electrical_components

    fetches 'electrical_components', :active, :passive, :electromechanical
  end

  class File < Base
    fetches 'file', :extension

    class << self
      def dir(segment_count: 3, root: nil, directory_separator: ::File::Separator)
        segments = Array.new(segment_count) { Internet.slug }
        [root, *segments].compact.join(directory_separator).squeeze(directory_separator)
      end

      def mime_type(media_type: nil)
        media_type ? fetch("file.mime_type.#{media_type}") : sample(sample(translate('faker.file.mime_type').values))
      end

      def file_name(dir: nil, name: nil, ext: nil, directory_separator: ::File::Separator)
        dir ||= dir(segment_count: 1)
        name ||= Lorem.word.downcase
        ext ||= extension
        "#{dir}#{directory_separator}#{name}.#{ext}"
      end
    end
  end

  class Hacker < Base
    flexible :hacker

    # Upstream's phrases; each {name} is drawn from the generator of that name.
    PHRASES = [
      'If we {verb} the {noun}, we can get to the {abbreviation} {noun} through the {adjective} {abbreviation} {noun}!',
      'We need to {verb} the {adjective} {abbreviation} {noun}!',
      'Try to {verb} the {abbreviation} {noun}, maybe it will {verb} the {adjective} {noun}!',
      "You can't {verb} the {noun} without {ingverb} the {adjective} {abbreviation} {noun}!",
      'Use the {adjective} {abbreviation} {noun}, then you can {verb} the {adjective} {noun}!',
      'The {abbreviation} {noun} is down, {verb} the {adjective} {noun} so we can {verb} the {abbreviation} {noun}!',
      "{ingverb} the {noun} won't do anything, we need to {verb} the {adjective} {abbreviation} {noun}!",
      "I'll {verb} the {adjective} {abbreviation} {noun}, that should {noun} the {abbreviation} {noun}!"
    ].freeze
    private_constant :PHRASES

    fetches 'hacker', :abbreviation, :adjective, :noun, :verb, :ingverb

    class << self
      def say_something_smart = sample(phrases)

      def phrases
        PHRASES.map do |phrase|
          filled = phrase.gsub(/\{(\w+)\}/) { public_send(::Regexp.last_match(1)) }
          phrase.start_with?('{') ? filled.capitalize : filled
        end
      end
    end
  end

  class ProgrammingLanguage < Base
    fetches 'programming_language', :name, :creator
  end

  class Source < Base
    class << self
      def hello_world(lang: :ruby) = fetch("source.hello_world.#{lang}")

      def print(str: 'some string', lang: :ruby)
        fetch("source.print.#{lang}").gsub('faker_string_to_print', str)
      end

      def print_1_to_10(lang: :ruby) = fetch("source.print_1_to_10.#{lang}") # rubocop:disable Naming/VariableNumber
    end
  end
end
