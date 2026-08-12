module Gizbar
  module Dialects
    # A dialect turns one bank's description field into contract fields.
    #
    # Backends handle the format: dates, amounts, balances, references,
    # statement structure. All of that is the same for every bank writing MT940.
    # What is not the same is the description field, which every bank fills
    # differently, and that is the whole of a dialect's job.
    #
    # Adding a bank means adding one subclass and one fixture. Nothing in the
    # contracts, the backends or the other dialects has to change.
    #
    # A dialect never raises over content it does not recognise. Losing a
    # counterparty name is survivable; losing a transaction is not, and a
    # statement being processed for anti-money-laundering has to import even
    # when part of its text makes no sense. Say so with `parsed: false` and the
    # statement reports it as {Gizbar::Statement#unparsed_ratio}.
    class Base
      # The keys every dialect returns, all of them always present so that a
      # caller never has to ask whether a dialect bothered.
      FIELDS = %i[
        operation
        operation_code
        operation_code_description
        purpose_code
        counterparty_name
        counterparty_address
        counterparty_iban
        title
        invoice_number
        payer_tax_id
        mandate_reference
        vat_amount
        remittance_tags
        group_key
        parsed
      ].freeze

      # The subset that maps straight onto {Gizbar::Transaction}. `parsed` is
      # the dialect reporting on itself, and feeds
      # {Gizbar::Statement#unparsed_ratio} rather than any transaction field.
      CONTRACT_FIELDS = (FIELDS - [:parsed]).freeze

      class << self
        # @return [Symbol] how this dialect is named in `dialect:` and in
        #   {Gizbar::Transaction#source_dialect}
        attr_reader :dialect_name

        def dialect_name=(name)
          @dialect_name = name
          Dialects.register(name, self)
        end

        # Whether this dialect recognises the shape of a description field.
        #
        # Called during detection against the descriptions of a real statement.
        # Answer on structure — a separator, a keyword, a subfield marker — and
        # never on content, because content varies between two statements from
        # the same bank and structure does not.
        #
        # @param details [String] one raw description field
        # @return [Boolean]
        def recognises?(details)
          raise NotImplementedError, "#{self} must say which descriptions it recognises"
        end
      end

      # Decompose one description field.
      #
      # @param details [String, nil] the description exactly as the statement
      #   carried it, or nil when the entry had none
      # @param context [Hash] what the format already established for this entry:
      #   :operation_code, :date, :amount, :credit_debit, :currency
      # @return [Hash] every key in {FIELDS}
      def call(details, context)
        raise NotImplementedError, "#{self.class} must decompose a description"
      end

      private

      # Everything nil, nothing claimed. Dialects start from this and fill in
      # what they recognise, so a new contract field cannot be forgotten in one
      # dialect and remembered in another.
      def blank_result(context)
        {
          operation: :unknown,
          operation_code: context[:operation_code],
          operation_code_description: nil,
          purpose_code: nil,
          counterparty_name: nil,
          counterparty_address: nil,
          counterparty_iban: nil,
          title: "",
          invoice_number: nil,
          payer_tax_id: nil,
          mandate_reference: nil,
          vat_amount: nil,
          remittance_tags: {},
          group_key: nil,
          parsed: false
        }
      end
    end
  end
end
