# frozen_string_literal: true

require_relative '../minitest'

module Minitest
  RERUN_STYLES = %w[rake lines names binstub].freeze
  private_constant :RERUN_STYLES

  def self.plugin_sprint_options(opts, options)
    opts.on('--rake [TASK]', 'Report how to re-run failures with rake.') do |task|
      options[:sprint] = :rake
      options[:rake_task] = task
    end
    opts.on('-r', '--rerun [STYLE]', RERUN_STYLES,
            'Report how to re-run failures using STYLE (names, lines).') do |style|
      options[:sprint] = (style || :lines).to_sym
    end
  end

  def self.plugin_sprint_init(options)
    return unless options[:sprint]

    require_relative 'sprint'
    reporter << case options[:sprint]
                when :rake then Sprint::RakeReporter.new(options[:rake_task])
                when :lines then Sprint::SprintReporter.new(:lines)
                else Sprint::SprintReporter.new
                end
  end
end
