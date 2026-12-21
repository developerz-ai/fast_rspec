# frozen_string_literal: true

module Faker
  class HTML < Base
    class << self
      def heading
        level = rand(1..6)
        "<h#{level}>#{Lorem.word.capitalize}</h#{level}>"
      end

      def paragraph(sentence_count: 3, supplemental: false, random_sentences_to_add: 0, exclude_words: nil)
        text = Lorem.paragraph(sentence_count: sentence_count, supplemental: supplemental,
                               random_sentences_to_add: random_sentences_to_add, exclude_words: exclude_words)
        "<p>#{text}</p>"
      end

      def emphasis = "<em>#{Lorem.paragraph(sentence_count: 1)}</em>"

      def ordered_list = "<ol>\n#{list_items}\n</ol>"

      def unordered_list = "<ul>\n#{list_items}\n</ul>"

      def code = "<code>#{Lorem.sentence(word_count: 1)}</code>"

      def table
        head = table_row('th')
        foot = table_row('td')
        body = Array.new(3) { table_row('td') }.join("\n")
        "<table>\n<thead>\n#{head}</thead>\n<tbody>\n#{body}</tbody>\n<tfoot>\n#{foot}</tfoot>\n</table>"
      end

      def script = "<script src=\"#{Internet.url}.js\"></script>"

      def link(rel: 'stylesheet') = "<link rel=\"#{rel}\" href=\"#{Internet.url}.css\">"

      def element(tag: 'div', content: Lorem.sentence(word_count: 3),
                  attributes: { class: Lorem.word, onclick: "#{Lorem.word}()" })
        "<#{tag} #{attributes.map { |name, value| "#{name}=\"#{value}\"" }.join(' ')}>#{content}</#{tag}>"
      end

      # The output of any other generator here.
      def random(exclude: [])
        names = available_methods - exclude.map(&:to_sym)
        __send__(names[rand(0..(names.length - 1))])
      end

      def sandwich(sentences: 3, repeat: 1)
        blocks = [heading]
        repeat.times { blocks << paragraph(sentence_count: sentences) << random(exclude: %i[script link]) }
        blocks.join("\n")
      end

      private

      def available_methods = (HTML.public_methods(false) - Base.methods).sort

      def list_items
        Array.new(rand(1..10)) { "<li>#{Lorem.sentence(word_count: 1)}</li>" }.join("\n")
      end

      def table_row(tag) = "<tr>\n#{Array.new(3) { "<#{tag}>#{Lorem.word}</#{tag}>\n" }.join}</tr>\n"
    end
  end

  class Markdown < Base
    class << self
      def headers = "#{fetch('markdown.headers')} #{Lorem.word.capitalize}"

      def emphasis
        words = Lorem.paragraph(sentence_count: 3).split
        position = rand(0..(words.length - 1))
        mark = fetch('markdown.emphasis')
        words[position] = "#{mark}#{words[position]}#{mark}"
        words.join(' ')
      end

      def ordered_list
        Array.new(rand(1..10)) { |index| "#{index}. #{Lorem.sentence(word_count: 1)} \n" }.join
      end

      def unordered_list = Array.new(rand(1..10)) { "* #{Lorem.sentence(word_count: 1)} \n" }.join

      def inline_code = "`#{Lorem.sentence(word_count: 1)}`"

      def block_code = "```ruby\n#{Lorem.sentence(word_count: 1)}\n```"

      def table
        head, *body = Array.new(3) { Array.new(3) { Lorem.word }.join(' | ') }
        [head, '---- | ---- | ----', *body].join("\n")
      end

      # The output of any other generator here, except the ones named.
      def random(*args)
        names = available_methods - args.map(&:to_sym)
        __send__(names[rand(0..(names.length - 1))])
      end

      def sandwich(sentences: 3, repeat: 1)
        blocks = [headers]
        repeat.times { blocks << Lorem.paragraph(sentence_count: sentences) << random }
        blocks.join("\n")
      end

      private

      def available_methods = (Markdown.public_methods(false) - Base.methods).sort
    end
  end
end
