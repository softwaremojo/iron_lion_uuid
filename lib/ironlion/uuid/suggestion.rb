# frozen_string_literal: true

require "did_you_mean"

module IronLion
  module UUID
    # Ends an error message with "Did you mean …?" when a mistyped name is close
    # to one IronLion knows, using Ruby's own spell checker. When nothing is
    # close, the message comes back unchanged.
    #
    #   Suggestion.append("unknown field :tenat", %i[tenat], %i[tenant node])
    #   # => "unknown field :tenat. Did you mean tenant?"
    #   Suggestion.append("… does not understand epoc:", %i[epoc], %i[epoch], suffix: ":")
    #   # => "… does not understand epoc:. Did you mean epoch:?"
    module Suggestion
      module_function

      def append(message, typed, known, suffix: "")
        matches = corrections(typed, known)
        return message if matches.empty?

        "#{message}. Did you mean #{matches.map { "#{it}#{suffix}" }.join(' or ')}?"
      end

      def corrections(typed, known)
        checker = DidYouMean::SpellChecker.new(dictionary: known.map(&:to_s))
        Array(typed).flat_map { checker.correct(it.to_s) }.uniq
      end
    end
  end
end
