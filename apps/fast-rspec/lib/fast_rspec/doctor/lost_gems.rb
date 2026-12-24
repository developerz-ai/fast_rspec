# frozen_string_literal: true

module FastRspec
  class Doctor
    # Gems that only the old stack brought along. Ours needs none of them, so a project that uses one
    # itself has to name it from now on.
    class LostGems
      # What each is required as, and the gem that needed it.
      KNOWN = {
        'diff-lcs' => ['diff/lcs', 'rspec'], 'addressable' => %w[addressable webmock], 'crack' => %w[crack webmock],
        'hashdiff' => %w[hashdiff webmock], 'docile' => %w[docile simplecov], 'i18n' => %w[i18n faker],
        'concurrent-ruby' => %w[concurrent faker], 'activesupport' => %w[active_support factory_bot],
        'bigdecimal' => %w[bigdecimal webmock], 'rexml' => %w[rexml webmock]
      }.freeze
      # What upstream's webmock has loaded, so that a project got by without a `require` of its own.
      LOADED = {
        'bigdecimal' => ['bigdecimal', /\bBigDecimal\(/], 'rexml' => ['rexml/document', /\bREXML::/],
        'hashdiff' => ['hashdiff', /\bHashdiff\./]
      }.freeze

      # Such as bigdecimal, up to Ruby 3.3.
      def self.part_of_ruby?(feature) = File.file?(File.join(RbConfig::CONFIG['rubylibdir'], "#{feature}.rb"))

      # `bundle` is what is left without the replaced gems, `sources` the text of the project's files
      # by name.
      def initialize(bundle, sources)
        @bundle = bundle
        @sources = sources
      end

      # [["diff-lcs", "rspec", ["lib/a.rb"]]], with what to require as a fourth if no file does.
      def findings
        return [] if @bundle.needs.empty?

        lost = KNOWN.except(*@bundle.needs.keys).reject { |_, (feature, _)| self.class.part_of_ruby?(feature) }
        lost.filter_map do |gem, (feature, origin)|
          files = files_with(%r{^\s*require[ (]\s*['"]#{feature}(?:/[^'"]*)?['"]})
          next [gem, origin, files] if files.any?

          feature, use = LOADED[gem]
          files = use ? files_with(/^[^#\n]*#{use}/) : []
          [gem, origin, files, feature] if files.any?
        end
      end

      private

      def files_with(pattern) = @sources.filter_map { |file, text| file if text.match?(pattern) }
    end
  end
end
