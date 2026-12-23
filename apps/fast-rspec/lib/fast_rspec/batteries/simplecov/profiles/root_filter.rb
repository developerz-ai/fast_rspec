# frozen_string_literal: true

SimpleCov.profiles.define(:root_filter) do
  skip { |file| !SimpleCov::UselessResultsRemover.inside_root?(file.filename) }
end
