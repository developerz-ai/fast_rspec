# frozen_string_literal: true

require 'tmpdir'
require 'fast_rspec/batteries/factory_bot'
require_relative '../support/ruby_command'

module FactoryBotTests
  User = Struct.new(:name, :email, :role, :id, :created_at, :saved) do
    def save! = self.saved = true
  end
  Post = Struct.new(:title, :author, :author_id) do
    def save! = true
  end

  # Every test starts from an empty registry and Ruby's defaults.
  class Case < Minitest::Test
    ROOT = File.expand_path('../../..', __dir__)

    private

    def define(&)
      FactoryBot.definition_file_paths = []
      FactoryBot.reload
      FactoryBot.define(&)
    end

    def raised(expected)
      yield
      raise Minitest::Assertion, "expected #{expected}"
    rescue expected => e
      e
    end

    # For what must be observed in a process of its own; returns its output.
    def ruby(script, *flags, chdir: ROOT)
      paths = %w[lib/compat lib].map { |dir| "-I#{File.join(ROOT, dir)}" }
      out, err, status = RubyCommand.capture({}, *paths, *flags, '-e', script, chdir: chdir)
      raise Minitest::Assertion, out + err unless status.success?

      (out + err).strip
    end
  end
end
