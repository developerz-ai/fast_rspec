# frozen_string_literal: true

module VCR
  include VariableArgsBlockCaller
  include Errors

  extend self

  CassetteMutex = Mutex.new

  attr_reader :configuration, :request_matchers, :request_ignorer, :library_hooks,
              :cassette_serializers, :cassette_persisters

  def configure
    yield configuration
  end

  def cassettes(context = current_context)
    linked = context.linked
    LinkedCassette.list(context.cassettes, linked ? cassettes(linked) : [])
  end

  def current_cassette = cassettes.last

  def insert_cassette(name, options = {})
    unless turned_on?
      return if ignore_cassettes?

      raise TurnedOffError, 'VCR is turned off.  You must turn it on before you can insert a cassette.  ' \
                            'Or you can use the `:ignore_cassettes => true` option to completely ignore ' \
                            'cassette insertions.'
    end
    if cassettes.any? { |cassette| cassette.name == name }
      raise ArgumentError, "There is already a cassette with the same name (#{name}).  " \
                           'You cannot nest multiple cassettes with the same name.'
    end

    Cassette.new(name, options).tap { |cassette| current_context.cassettes.push(cassette) }
  end

  def eject_cassette(options = {})
    cassette = current_cassette
    cassette&.eject(options)
    cassette
  ensure
    current_context.cassettes.delete(cassette)
  end

  def use_cassette(name, options = {}, &block)
    unless block
      raise ArgumentError, '`VCR.use_cassette` requires a block. If you cannot wrap your code in a block, ' \
                           'use `VCR.insert_cassette` / `VCR.eject_cassette` instead.'
    end

    cassette = insert_cassette(name, options)
    begin
      call_block(block, cassette)
    rescue StandardError
      cassette&.run_failed!
      raise
    ensure
      eject_cassette
    end
  end

  # Nested, the last one outermost.
  def use_cassettes(cassettes, &block)
    *rest, cassette = cassettes
    use_cassette(cassette[:name], cassette[:options] || {}) do
      rest.empty? ? yield : use_cassettes(rest, &block)
    end
  end

  def cucumber_tags(&block)
    yield CucumberTags.new(block.binding.receiver)
  end

  def turn_off!(options = {})
    if (cassette = current_cassette)
      raise CassetteInUseError, "A VCR cassette is currently in use (#{cassette.name}). " \
                                'You must eject it before you can turn VCR off.'
    end

    invalid = options.keys - [:ignore_cassettes]
    raise ArgumentError, "You passed some invalid options: #{invalid.inspect}" if invalid.any?

    current_context.ignore_cassettes = options.fetch(:ignore_cassettes, false)
    current_context.turned_off = true
  end

  def turn_on!
    current_context.turned_off = false
  end

  def turned_off(options = {})
    turn_off!(options)
    begin
      yield
    ensure
      turn_on!
    end
  end

  def turned_on(options = {})
    turn_on!
    begin
      yield
    ensure
      turn_off!(options)
    end
  end

  def turned_on? = current_context.turned_on?

  def http_interactions = current_cassette&.http_interactions || Cassette::HTTPInteractionList::NullList

  def real_http_connections_allowed?
    cassette = current_cassette
    return cassette.recording? if cassette

    configuration.allow_http_connections_when_no_cassette? || !turned_on?
  end

  def record_http_interaction(interaction)
    cassette = current_cassette
    return if cassette.nil? || request_ignorer.ignore?(interaction.request)

    cassette.record_http_interaction(interaction)
  end

  def link_context(from_thread, to_key) = @contexts.link(from_thread, to_key)

  def unlink_context(key) = @contexts.unlink(key)

  # For thread pools: see Contexts#isolate!.
  def isolate_thread! = @contexts.isolate!

  def fibers_available? = true

  private

  def current_context = @contexts.current

  def ignore_cassettes? = current_context.ignore_cassettes

  def initialize_ivars
    @contexts = Contexts.new
    @configuration = Configuration.new
    @request_matchers = RequestMatcherRegistry.new
    @request_ignorer = RequestIgnorer.new
    @library_hooks = LibraryHooks.new
    @cassette_serializers = Cassette::Serializers.new
    @cassette_persisters = Cassette::Persisters.new
  end

  initialize_ivars
end
