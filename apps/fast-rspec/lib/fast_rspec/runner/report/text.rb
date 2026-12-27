# frozen_string_literal: true

module FastRspec
  module Runner
    class Report
      # For a terminal, and for whoever reads along there: what is broken, what cannot be relied on, what is slow.
      class Text
        # So many lines of one kind. `--json` has them all.
        MOST = 10

        def initialize(suites)
          @suites = suites
        end

        def lines = @suites.flat_map { |suite| [*of(suite), ''] }[..-2]

        private

        def of(suite)
          [*(Phrases.headline(suite) if suite[:groups].positive?),
           *list('Failed the last time:', suite[:failed]) { |test| failed(test) },
           *list('Failed, and passed when run again, alone:', suite[:clashes]) { |clash| Phrases.clash(clash) },
           *list('What holds up the next run:', Phrases.limits(suite)) { |limit| limit },
           *list('Slower than others:', suite[:slowest]) { |slow| Phrases.slow(slow) }]
        end

        def list(title, items, &)
          return [] if items.empty?

          more = "  and #{items.size - MOST} more: see --json" if items.size > MOST
          ['', title, *items.first(MOST).map(&).map { |text| "  #{text}" }, *more]
        end

        def failed(test)
          message = Aftermath.line(test[:message]) if test[:message]
          [*Phrases.failure(test), *message, *test[:run]].join("\n    ")
        end
      end
    end
  end
end
