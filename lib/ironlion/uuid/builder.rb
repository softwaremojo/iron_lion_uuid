# frozen_string_literal: true

module IronLion
  module UUID
    # The receiver of a format block. Every method call is a field declaration,
    # name first: `tenant bits: 20`. It inherits from BasicObject so that
    # ordinary names (hash, format, display, ...) are free to be fields.
    class Builder < BasicObject
      def self.build(&block)
        unless block
          ::Kernel.raise ::IronLion::UUID::ConfigurationError,
                         "a format needs a block of field declarations"
        end

        builder = new
        block.arity == 1 ? yield(builder) : builder.instance_eval(&block)
        ::IronLion::UUID::Format.new(builder.__declarations__)
      end

      def initialize
        @declarations = []
      end

      def __declarations__
        @declarations
      end

      def method_missing(name, *args, **options, &block)
        unless args.empty? && block.nil?
          ::Kernel.raise ::IronLion::UUID::ConfigurationError,
                         "declare fields as `#{name} bits: 16`; positional arguments and blocks are not accepted"
        end

        @declarations << ::IronLion::UUID::Declaration.parse(name, options)
        nil
      end

      def respond_to_missing?(*)
        true
      end
    end
  end
end
