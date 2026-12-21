# frozen_string_literal: true

module FastRspec
  module Batteries
    module Faker
      # Turns a simple regular expression into a string it matches. The passes, and so the draws
      # they make, run in upstream's order: the same seed has to give the same string.
      # Not supported, as upstream: `.`, `*`, `+`, open ranges, lookarounds, nested groups.
      class Regexify
        # A set, a group or one (escaped) character, each with an explicit `{from,to}` count.
        REPEATED = [
          /(\[[^\]]++\])\{(\d+),(\d+)\}/,
          /(\([^)]++\))\{(\d+),(\d+)\}/,
          /(\\?.)\{(\d+),(\d+)\}/
        ].freeze
        GROUP = /\((.*?)\)/
        SET = /\[([^\]]++)\]/
        private_constant :REPEATED, :GROUP, :SET

        def initialize(source, generator)
          @source = source.respond_to?(:source) ? source.source : source
          @generator = generator
        end

        def to_s
          text = with_explicit_counts
          text = with_counts_drawn(text) if text.include?('{')
          text = text.gsub(GROUP) { |group| pick(group.delete('()').split('|')) } if text.include?('(')
          text = with_sets_drawn(text) if text.include?('[')
          text = text.gsub('\d') { pick(::Faker::Base::Numbers) } if text.include?('\d')
          text = text.gsub('\w') { pick(::Faker::Base::Letters) } if text.include?('\w')
          text
        end

        private

        def with_explicit_counts
          @source.gsub(%r{^/?\^?}, '').gsub(%r{\$?/?$}, '').gsub(/\{(\d+)\}/, '{\1,\1}').gsub('?', '{0,1}')
        end

        def with_counts_drawn(text)
          REPEATED.inject(text) do |result, pattern|
            result.gsub(pattern) do
              part, from, to = Regexp.last_match.captures
              part * pick((from.to_i..to.to_i).to_a)
            end
          end
        end

        # All ranges of all sets first, then one character per set. Drawing code points and indexes
        # rather than one-character strings makes the same draws without building the strings.
        def with_sets_drawn(text)
          text = text.gsub(SET) do |set|
            set.gsub(/\w-\w/) { |range| pick((range[0].ord..range[2].ord).to_a)&.chr(Encoding::UTF_8) }
          end
          text.gsub(SET) do |set|
            characters = set[1...-1]
            characters[pick((0...characters.length).to_a)]
          end
        end

        def pick(list) = @generator.sample(list)
      end
    end
  end
end
