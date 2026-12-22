# frozen_string_literal: true

module FastRspec
  module Isolation
    module Redis
      # Logical databases that nobody else uses: no other worker, no other run of this or another
      # project, and no developer, whose data would be gone with the first FLUSHDB of a test.
      #
      # A claim is the name of the connection it is made over, so it ends with the worker, however
      # that ends. What a killed worker leaves behind can be told from a developer's data by a list
      # of the databases in use, which the last worker to end takes with it.
      class Claims
        NAME = 'fast_rspec:'
        LIST = 'fast_rspec:databases'

        # Never handed out: database 0, where data tends to live, and the last one, which holds the
        # list and the namespaces.
        def initialize(link, count, avoid)
          @link = link
          @last = count - 1
          # No two workers begin with the same.
          @candidates = ((1...@last).to_a.reverse - avoid).rotate(Runner.worker_id)
          @held = []
        end

        # The number of a database, empty; nil when there is none to be had.
        def take
          while (number = free.first)
            next unless uncontested?(number)

            @held << number
            @link.ask_in(@last, ['SADD', LIST, number.to_s])
            empty(number)
            return number
          end
          @link.ask('CLIENT', 'SETNAME', name) if @contested # which the lost number is still part of
          nil
        end

        def release
          return if @held.empty?

          empty(*@held)
          @link.ask_in(@last, ['SREM', LIST, *@held.map(&:to_s)])
        end

        private

        # Nothing, where we may not ask what is in use.
        def free
          clients, keyspace = @link.ask_all(%w[CLIENT LIST], %w[INFO keyspace])
          return [] unless clients && keyspace

          filled = keyspace.scan(/^db(\d+):/).map { |(number)| number.to_i }
          @candidates - @held - claimed(clients) - (filled - listed)
        end

        def claimed(clients)
          clients.scan(/ name=#{NAME}([\d,]+)/o).flat_map { |(numbers)| numbers.split(',').map(&:to_i) }
        end

        def listed = Array(@link.ask_in(@last, ['SMEMBERS', LIST]).first).map(&:to_i)

        # Of two that go for a number at once, the second sees the first.
        def uncontested?(number)
          *, (clients,) = @link.ask_all(%w[MULTI], %w[CLIENT LIST], ['CLIENT', 'SETNAME', name(number)], %w[EXEC])
          others = clients.to_s.lines.grep_v(/\Aid=#{id} /)
          @contested = claimed(others.join).include?(number)
          !@contested
        end

        def name(*more) = "#{NAME}#{[*@held, *more].join(',')}"

        def id = @id ||= @link.ask('CLIENT', 'ID')

        # A script, because it ends where a SELECT fails.
        def empty(*numbers) = @link.ask(*Namespace.emptying(numbers.flat_map { |number| [number.to_s, '*'] }))
      end
    end
  end
end
