# frozen_string_literal: true

module IronLion
  module UUID
    # Mints IronLion ids in Ruby, before create, when the database can't.
    #
    # Normally ActiveRecord leaves the id NULL and IronLion's insert trigger
    # fills it from the row's columns and `ironlion.<field>` settings. A
    # `from:` resolver is a Ruby lambda, so the trigger can't run it. When the
    # format has any field with `from:`, every model on an IronLion table gets
    # its id here instead. The trigger stays installed for raw SQL and bulk
    # inserts, which don't run resolvers.
    #
    # The Railtie includes this into ActiveRecord::Base.
    module RecordIds
      def self.included(base)
        base.extend(ClassMethods)
        base.before_create(:assign_ironlion_id, if: :mint_ironlion_id_in_ruby?)
      end

      # Whether a model's ids are minted in Ruby, worked out once per class and
      # format.
      module ClassMethods
        def ironlion_ids_in_ruby?
          return false unless IronLion::UUID.configured?

          format = IronLion::UUID.format
          cached = @ironlion_ids_in_ruby
          return cached.last if cached&.first.equal?(format)

          answer = !abstract_class? && format.from_fields.any? && ironlion_table?
          @ironlion_ids_in_ruby = [format, answer]
          answer
        end

        private

        def ironlion_table?
          table_exists? && with_connection { Installer.ironlion_table?(it, table_name) }
        end
      end

      private

      def mint_ironlion_id_in_ruby? = self.class.ironlion_ids_in_ruby?

      def assign_ironlion_id
        self.id ||= IronLion::UUID.generate(self).to_s
      end
    end
  end
end
