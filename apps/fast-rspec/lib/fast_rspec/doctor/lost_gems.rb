# frozen_string_literal: true

module FastRspec
  class Doctor
    # Gems that only the old stack brought along. Ours needs none of them, so a project that requires
    # one itself has to name it from now on.
    class LostGems
      # What each is required as, and the gem that needed it.
      KNOWN = {
        'diff-lcs' => ['diff/lcs', 'rspec'], 'addressable' => %w[addressable webmock], 'crack' => %w[crack webmock],
        'hashdiff' => %w[hashdiff webmock], 'docile' => %w[docile simplecov], 'i18n' => %w[i18n faker],
        'concurrent-ruby' => %w[concurrent faker], 'activesupport' => %w[active_support factory_bot]
      }.freeze

      # `bundle` is what is left without the replaced gems, `sources` the text of the project's files
      # by name.
      def initialize(bundle, sources)
        @bundle = bundle
        @sources = sources
      end

      # [["diff-lcs", "rspec", ["lib/a.rb"]]]
      def findings
        return [] if @bundle.needs.empty?

        KNOWN.except(*@bundle.needs.keys).filter_map do |gem, (feature, origin)|
          pattern = %r{^\s*require[ (]\s*['"]#{feature}(?:/[^'"]*)?['"]}
          files = @sources.filter_map { |file, text| file if text.match?(pattern) }
          [gem, origin, files] if files.any?
        end
      end
    end
  end
end
