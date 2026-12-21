# frozen_string_literal: true

module FastRspec
  module Batteries
    module SimpleCov
      # Sends counters between processes. Most files are untouched by most workers, and most
      # lines of a touched file are too, so a file the parent knows travels as its hits only:
      # "lines" is { index => hits } instead of an array.
      module CounterMerge
        module_function

        # `coverage` without whatever is zero. Files not in `known` stay whole: the parent never
        # loaded them and needs their shape.
        def counted(coverage, known)
          coverage.each_with_object({}) do |(path, modes), result|
            modes = nonzero(modes) if known.key?(path)
            result[path] = modes unless modes.empty?
          end
        end

        def nonzero(modes)
          {
            'lines' => nonzero_lines(modes['lines']),
            'branches' => modes['branches'] && nonzero_branches(modes['branches']),
            'methods' => modes['methods'] && nonzero_values(modes['methods'])
          }.reject { |_mode, hits| hits.nil? || hits.empty? }
        end

        def nonzero_lines(lines)
          return unless lines&.any? { |hits| hits&.positive? }

          lines.each_with_index.with_object({}) { |(hits, index), found| found[index] = hits if hits&.positive? }
        end

        def nonzero_branches(branches)
          branches.transform_values { |arms| nonzero_values(arms) }.reject { |_condition, arms| arms.empty? }
        end

        def nonzero_values(hits) = hits.reject { |_key, count| count.zero? }

        # Adds `counters`, whole or not, to `coverage` in place.
        def add(coverage, counters)
          counters.each do |path, modes|
            file = coverage[path]
            next coverage[path] = modes unless file

            # Ruby hands out frozen arrays; one copy serves all that follows.
            file['lines'] = file['lines'].dup if file['lines'].frozen?
            add_lines(file['lines'], modes['lines']) if modes['lines']
            modes['branches']&.each { |condition, arms| add_values(file['branches'][condition] ||= {}, arms) }
            add_values(file['methods'], modes['methods']) if modes['methods']
          end
        end

        def add_lines(lines, hits)
          return hits.each { |index, count| lines[index] = lines[index].to_i + count } if hits.is_a?(Hash)

          hits.each_with_index { |count, index| lines[index] = lines[index].to_i + count if count }
        end

        def add_values(values, hits)
          hits.each { |key, count| values[key] = values.fetch(key, 0) + count }
        end
      end
    end
  end
end
