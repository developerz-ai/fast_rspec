# frozen_string_literal: true

require 'generators/rspec'

module Rspec
  module Generators
    class MailboxGenerator < Base
      def create_mailbox_spec
        template 'mailbox_spec.rb.erb',
                 target_path('mailboxes', class_path, "#{with_suffix(file_name, '_mailbox')}_spec.rb")
      end
    end
  end
end
