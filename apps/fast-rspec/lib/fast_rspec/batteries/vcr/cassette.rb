# frozen_string_literal: true

module VCR
  # A named recording: what was on disk before, what has been recorded since, and the rules for
  # replaying one and adding to the other.
  class Cassette
    include Logger::Mixin

    autoload :ERBRenderer,         'fast_rspec/batteries/vcr/erb_renderer'
    autoload :HTTPInteractionList, 'fast_rspec/batteries/vcr/http_interaction_list'
    autoload :Migrator,            'fast_rspec/batteries/vcr/migrator'

    VALID_RECORD_MODES = %i[all none new_episodes once].freeze
    # Options that also apply as tags, which is how the built-in hooks find their cassettes.
    TAG_OPTIONS = %i[update_content_length_header preserve_exact_body_bytes decode_compressed_response
                     recompress_response].freeze
    VALID_OPTIONS = (%i[record record_on_error erb match_requests_on re_record_interval tag tags
                        allow_playback_repeats allow_unused_http_interactions exclusive serialize_with
                        persist_with persister_options clean_outdated_http_interactions
                        drop_unused_requests] + TAG_OPTIONS).freeze
    private_constant :TAG_OPTIONS, :VALID_OPTIONS

    attr_reader :name, :record_mode, :record_on_error, :match_requests_on, :erb, :re_record_interval,
                :clean_outdated_http_interactions, :drop_unused_requests, :tags, :new_recorded_interactions

    def initialize(name, options = {})
      @name = name
      @options = VCR.configuration.default_cassette_options.merge(options)
      @mutex = Mutex.new
      @new_recorded_interactions = []
      @run_failed = false
      reject_invalid_options
      extract_options
      reject_invalid_record_mode
      log { "Initialized with options: #{described(@options)}" }
    end

    def eject(options = {})
      write_recorded_interactions if should_write_recorded_interactions_to_disk?
      return if @allow_unused_http_interactions || options[:skip_no_unused_interactions_assertion]
      return if $! # rubocop:disable Style/SpecialGlobalVars -- the block's own error must not be hidden by ours

      http_interactions.assert_no_unused_interactions!
    end

    def run_failed!
      @run_failed = true
    end

    def run_failed? = @run_failed

    def should_write_recorded_interactions_to_disk? = !run_failed? || record_on_error

    def http_interactions
      @mutex.synchronize do
        @http_interactions ||= HTTPInteractionList.new(record_mode == :all ? [] : previously_recorded_interactions,
                                                       match_requests_on, @allow_playback_repeats, @parent_list,
                                                       log_prefix)
      end
    end

    def record_http_interaction(interaction)
      VCR::CassetteMutex.synchronize do
        log do
          "Recorded HTTP interaction #{request_summary(interaction.request, match_requests_on)} => " \
            "#{response_summary(interaction.response)}"
        end
        new_recorded_interactions << interaction
      end
    end

    def file
      unless @persister.respond_to?(:absolute_path_to_file)
        raise NotImplementedError, 'The configured cassette persister does not support resolving file paths'
      end

      @persister.absolute_path_to_file(storage_key)
    end

    def recording?
      case record_mode
      when :none then false
      when :once then raw_cassette_bytes.to_s.empty?
      else true
      end
    end

    def serializable_hash
      hash = { 'http_interactions' => interactions_to_record.map(&:to_hash), 'recorded_with' => "VCR #{VCR.version}" }
      hash['metadata'] = metadata unless metadata.empty? # which a before_record hook may just have filled
      hash
    end

    # Whatever a suite wants to keep with the recording. One that records, also with :new_episodes, starts
    # without and is written with what it has been given since, as by VCR 6.4.1.
    def metadata = @metadata ||= recording? ? {} : deserialized_hash['metadata'] || {}

    def originally_recorded_at
      @originally_recorded_at ||= previously_recorded_interactions.map(&:recorded_at).min
    end

    def linked? = false

    private

    def reject_invalid_options
      invalid = @options.keys - VALID_OPTIONS
      return if invalid.empty?

      raise ArgumentError, "You passed the following invalid options to VCR::Cassette.new: #{invalid.inspect}."
    end

    def reject_invalid_record_mode
      return if VALID_RECORD_MODES.include?(record_mode)

      raise ArgumentError, "#{record_mode} is not a valid cassette record mode.  " \
                           "Valid modes are: #{VALID_RECORD_MODES.inspect}"
    end

    def extract_options
      %i[record_on_error erb match_requests_on re_record_interval clean_outdated_http_interactions
         allow_playback_repeats allow_unused_http_interactions drop_unused_requests].each do |name|
        instance_variable_set(:"@#{name}", @options[name])
      end
      @tags = Array(@options.fetch(:tags) { @options[:tag] }) + TAG_OPTIONS.select { |tag| @options[tag] }
      @serializer = VCR.cassette_serializers[@options[:serialize_with]]
      @persister = VCR.cassette_persisters[@options[:persist_with]]
      @record_mode = re_record?(@options[:record]) ? :all : @options[:record]
      @parent_list = @options[:exclusive] ? HTTPInteractionList::NullList : VCR.http_interactions
    end

    def re_record?(record_mode)
      # The mode last: asking for the date reads the cassette, and a damaged one is to show even with :none.
      return false if !@re_record_interval || !originally_recorded_at || record_mode == :none

      now = Time.now
      info = "previously recorded at: '#{originally_recorded_at}'; now: '#{now}'; " \
             "interval: #{@re_record_interval} seconds"
      outdated = originally_recorded_at + @re_record_interval < now
      possible = outdated && InternetConnection.available?
      log do
        if possible then "re-recording (#{info})."
        elsif outdated then "Not re-recording because no internet connection is available (#{info})."
        else "Not re-recording since the interval has not elapsed (#{info})."
        end
      end
      possible
    end

    # Hash#inspect reads differently since Ruby 3.4.
    def described(value)
      return value.inspect unless value.is_a?(Hash)

      "{#{value.map { |key, nested| "#{key.inspect}=>#{described(nested)}" }.join(', ')}}"
    end

    def storage_key = @storage_key ||= "#{name}.#{@serializer.file_extension}"

    def raw_cassette_bytes
      @raw_cassette_bytes ||= begin
        @stored_bytes ||= @persister[storage_key]
        ERBRenderer.new(@stored_bytes, erb, name).render
      end
    end

    def previously_recorded_interactions
      @previously_recorded_interactions ||= raw_cassette_bytes.to_s.empty? ? [] : load_interactions
    end

    def load_interactions
      interactions = deserialized_hash['http_interactions'].map { |hash| HTTPInteraction.from_hash(hash) }
      invoke_hook(:before_playback, interactions)
      invoke_hook(:recompress_response, interactions) # last: hooks replace text in what is readable
      # A hook may have put something else than a string there, for a custom matcher to use.
      interactions.reject do |interaction|
        interaction.request.uri.is_a?(String) && VCR.request_ignorer.ignore?(interaction.request)
      end
    end

    def deserialized_hash
      hash = @serializer.deserialize(raw_cassette_bytes)
      return hash if hash.is_a?(Hash) && hash['http_interactions'].is_a?(Array)

      raise Errors::InvalidCassetteFormatError,
            "#{file} does not appear to be a valid VCR 2.0 cassette. VCR 1.x cassettes are not valid with " \
            'VCR 2.0. When upgrading from VCR 1.x, it is recommended that you delete all your existing cassettes ' \
            'and re-record them, or use the provided vcr:migrate_cassettes rake task to migrate them. For more ' \
            'info, see the VCR upgrade guide.'
    end

    def write_recorded_interactions
      return if new_recorded_interactions.empty?
      return persist(content) unless @persister.respond_to?(:exclusively)

      loop do
        current = @persister[storage_key]
        return if recorded_meanwhile?(current)

        # Not within the lock, as hooks may wait for a thread or a program that records a cassette, too.
        new_content = content
        break if @persister.exclusively(storage_key) { @persister[storage_key] == current && persist(new_content) }
      end
    end

    # nil if there is nothing to write.
    def content
      hash = serializable_hash
      @serializer.serialize(hash) if hash['http_interactions'].any?
    end

    def persist(content)
      @persister[storage_key] = content if content
      true
    end

    # Tests running in parallel can record the same cassette at the same time. With :once, the
    # first recording is the cassette; with other modes, ours is added to what is there by now.
    def recorded_meanwhile?(current)
      return false if current.nil? || current == @stored_bytes
      return true if record_mode == :once

      @stored_bytes = current
      @raw_cassette_bytes = @previously_recorded_interactions = nil
      false
    end

    def interactions_to_record
      # Hooks change what is written, not what is being replayed.
      merged_interactions.map { |interaction| HTTPInteraction.from_hash(interaction.to_hash) }
                         .tap { |interactions| invoke_hook(:before_record, interactions) }
    end

    def merged_interactions
      return new_recorded_interactions if drop_unused_requests

      up_to_date(record_mode == :all ? not_recorded_again : previously_recorded_interactions) +
        new_recorded_interactions
    end

    def not_recorded_again
      recorded = HTTPInteractionList.new(new_recorded_interactions, match_requests_on)
      previously_recorded_interactions.reject { |interaction| recorded.response_for(interaction.request) }
    end

    def up_to_date(interactions)
      return interactions unless clean_outdated_http_interactions && re_record_interval

      interactions.take_while { |interaction| interaction.recorded_at > Time.now - re_record_interval }
    end

    def invoke_hook(type, interactions)
      interactions.delete_if do |interaction|
        hook_aware = interaction.hook_aware
        VCR.configuration.invoke_hook(type, hook_aware, self)
        hook_aware.ignored?
      end
    end

    def log_prefix = "[Cassette: '#{name}'] "
  end
end
