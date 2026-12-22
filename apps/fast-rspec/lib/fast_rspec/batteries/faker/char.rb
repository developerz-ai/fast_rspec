# frozen_string_literal: true

module Faker
  # Reduces names to the characters logins and domains accept.
  module Char
    UMLAUTS = { 'ä' => 'ae', 'ö' => 'oe', 'ü' => 'ue', 'ß' => 'ss' }.freeze
    # BGN/PCGN romanizations, by lowercase letter; a letter without one is dropped.
    UKRAINIAN = {
      'а' => 'a', 'б' => 'b', 'в' => 'v', 'г' => 'h', 'ґ' => 'g', 'д' => 'd', 'е' => 'e', 'є' => 'ye', 'ж' => 'zh',
      'з' => 'z', 'и' => 'y', 'і' => 'i', 'ї' => 'yi', 'й' => 'y', 'к' => 'k', 'л' => 'l', 'м' => 'm', 'н' => 'n',
      'о' => 'o', 'п' => 'p', 'р' => 'r', 'с' => 's', 'т' => 't', 'у' => 'u', 'ф' => 'f', 'х' => 'kh', 'ц' => 'ts',
      'ч' => 'ch', 'ш' => 'sh', 'щ' => 'shch', 'ю' => 'yu', 'я' => 'ya'
    }.freeze
    # Upstream maps "ы" to a Cyrillic "у", which `prepare` then strips: kept for equal output.
    RUSSIAN = {
      'а' => 'a', 'б' => 'b', 'в' => 'v', 'г' => 'h', 'д' => 'd', 'е' => 'e', 'ж' => 'zh', 'з' => 'z', 'и' => 'i',
      'й' => 'y', 'к' => 'k', 'л' => 'l', 'м' => 'm', 'н' => 'n', 'о' => 'o', 'п' => 'p', 'р' => 'r', 'с' => 's',
      'т' => 't', 'у' => 'u', 'ф' => 'f', 'х' => 'kh', 'ц' => 'ts', 'ч' => 'ch', 'ш' => 'sh', 'щ' => 'shch',
      'ы' => 'у', 'э' => 'e', 'ю' => 'yu', 'я' => 'ya'
    }.freeze
    private_constant :UMLAUTS, :UKRAINIAN, :RUSSIAN

    class << self
      def prepare(string)
        string = fix_umlauts(romanize_cyrillic(string)) unless string.ascii_only?
        string.delete('^A-Za-z0-9_-').downcase
      end

      # Case-insensitively "ß" also matches "ss", which stays.
      def fix_umlauts(string)
        string.gsub(/[äöüß]/i) { |letter| UMLAUTS.fetch(letter.downcase, letter.downcase) }
      end

      def romanize_cyrillic(string)
        case Config.locale
        when 'uk' then string.gsub(/[а-яА-ЯіїєґІЇЄҐ]/) { |letter| UKRAINIAN[letter.downcase] }
        when 'ru' then string.gsub(/[а-яА-Я]/) { |letter| RUSSIAN[letter.downcase] }
        else string
        end
      end
    end
  end
end
