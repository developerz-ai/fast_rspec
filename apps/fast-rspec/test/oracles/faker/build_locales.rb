# frozen_string_literal: true

require 'fileutils'
require 'json'
require 'yaml'

# Builds the battery's locale data from the YAML of the pinned upstream checkout:
#
#   bundle exec rake test:oracles ORACLE=faker   # fetches the checkout
#   ruby test/oracles/faker/build_locales.rb     # rewrites lib/fast_rspec/batteries/faker/locales
#
# en.json holds English, about half of the data, and others.json every other locale, with one
# module per line. Our reader (lib/fast_rspec/batteries/faker/locales.rb) parses only the modules it
# is asked for; index.json tells it the bytes they occupy. I18n loads en.rb and others.rb, which ask
# our reader for everything. The same checkout always gives the same bytes.
class LocaleBuilder
  ROOT = File.expand_path('../../..', __dir__)
  SOURCE = File.join(ROOT, 'tmp/oracles/faker')
  TARGET = File.join(ROOT, 'lib/fast_rspec/batteries/faker/locales')

  def initialize(source: SOURCE, target: TARGET)
    @source = source
    @target = target
  end

  def call
    locales = merged_locales
    raise "no locale files under #{@source}/lib/locales" if locales.empty?

    FileUtils.rm_rf(@target)
    FileUtils.mkdir_p(@target)
    index = write_data('en.json', locales.slice('en')).merge(write_data('others.json', locales.except('en')))
    write('index.json', "{\n#{lines(index)}\n}\n")
    %w[en others].each { |name| write("#{name}.rb", for_i18n(name)) }
    write('LICENSE', license)
    # A checkout that converts line endings would move the offsets.
    write('.gitattributes', "*.json -text linguist-generated\n")
  end

  private

  def write(name, text) = File.write(File.join(@target, name), text)

  # Returns { locale => { module => [byte offset, byte length] } }.
  def write_data(name, locales)
    index = {}
    text = +"{\n"
    locales.each do |locale, data|
      text << ",\n" unless index.empty?
      block = render(locale, data)
      index[locale] = index_of(block, text.bytesize)
      text << block
    end
    write(name, text << "\n}\n")
    index
  end

  # Upstream spreads a locale over files that I18n merges in load path order.
  def merged_locales
    Dir[File.join(@source, 'lib/locales/**/*.yml')].each_with_object({}) do |path, locales|
      merge(locales, YAML.safe_load_file(path, aliases: true))
    end
  end

  def merge(target, data)
    target.merge!(data) do |_key, old, new|
      old.is_a?(Hash) && new.is_a?(Hash) ? merge(old, new) : new
    end
  end

  # Keys outside "faker" (date formats) get lines of their own, before the modules.
  def render(locale, data)
    modules = data.fetch('faker')
    others = data.except('faker')
    clash = modules.keys & others.keys
    raise "#{locale}: #{clash.join(', ')} is both a module and a top-level key" if clash.any?

    "#{locale.to_json}:{\n#{lines(others)}#{",\n" if others.any?}\"faker\":{\n#{lines(modules)}\n}}"
  end

  def index_of(text, offset)
    text.each_line.with_object({}) do |line, found|
      name = line[/\A"([^"]+)":/, 1]
      value = line.delete_suffix("\n").delete_suffix(',').delete_prefix("\"#{name}\":")
      found[name] = [offset + name.bytesize + 3, value.bytesize] if name && value != '{'
      offset += line.bytesize
    end
  end

  def lines(entries) = entries.map { |key, value| "#{key.to_json}:#{JSON.generate(value)}" }.join(",\n")

  def for_i18n(name)
    <<~RUBY
      # frozen_string_literal: true

      FastRspec::Batteries::Faker::Locales.file('#{name}')
    RUBY
  end

  def license
    <<~TEXT
      The locale data in this directory is faker's (https://github.com/faker-ruby/faker,
      v3.8.0), converted from YAML to JSON. The phrases and tables in ../generators that
      upstream keeps in its Ruby code come from there too. It is used under faker's license:

      #{File.read(File.join(@source, 'License.txt'))}
    TEXT
  end
end

LocaleBuilder.new.call if $PROGRAM_NAME == __FILE__
