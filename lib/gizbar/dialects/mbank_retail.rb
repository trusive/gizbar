require "bigdecimal"
require "digest"

require_relative "base"
require_relative "../money"
require_relative "../normalize"
require_relative "mbank_retail/operation_codes"

module Gizbar
  module Dialects
    # mBank's retail MT940 — "wyciągi dzienne i miesięczne w części detalicznej
    # mBanku".
    #
    # The description is a code, then subfields introduced by a tilde:
    #
    #   :86:150
    #   :86:150~00B150PRZELEW ZEWNĘTRZNY PRZY
    #   ~20FAKTURA NR FV 0004/2026
    #   ~21 … ~28
    #   ~2910000005000000000000000044
    #   ~3010000005
    #   ~31000000000000000044
    #   ~32WIELKIE PRZEDSIĘBIORSTWO H
    #   ~33ANDLOWE SPÓŁKA AKCYJNA UL.
    #   ~34150
    #   ~38PL1610000005000000000000000044
    #   ~62 NOWA 64 00-005 WARSZAWA
    #   ~63
    #
    # Three things about that are worth knowing before reading the code.
    #
    # The field really is written twice — the bank's own specification says
    # "pole występuje dwukrotnie" — first as the bare code, then in full. Only
    # the second carries anything. A parser that keeps the first produces
    # transactions with no counterparty and no title, and says nothing about it,
    # so {Gizbar::Statement#unparsed_ratio} going to 1.0 is what catches that.
    #
    # The subfield numbers look like the German MT940 convention and do not mean
    # the same things. There, ~20-~29 are all payment purpose. Here ~20-~28 are
    # the purpose and ~29 is the counterparty's account number, so treating them
    # the same way glues an account number onto the end of the title.
    #
    # Every subfield is 27 characters and the bank hard-wraps into them without
    # regard for words, so text is reassembled by plain concatenation with no
    # separator — joining with a space puts one inside a word. What that cannot
    # undo is the wrapping itself: ~32 and ~33 give a 54-character slot with no
    # delimiter against the address in ~62 and ~63, so a long name arrives
    # truncated and often already containing the start of a street. The name is a
    # weak key to match on; the counterparty account is the reliable one.
    class MbankRetail < Base
      self.dialect_name = :mbank_retail

      # The code, then subfields. The code repeats inside ~00 after a literal
      # "B", and again in ~34, and once more in the :61: line — all four agree on
      # every entry of the statement this was written against.
      LEADING_CODE = /\A(?<code>[0-9A-Z]{3})(?=~|\z)/
      # A subfield ends at the next tilde or at the end of its line. Each one
      # occupies a line of its own except ~00, which shares the first line with
      # the leading code, so both terminators are needed.
      SUBFIELD = /~(?<tag>\d{2})(?<value>[^~\r\n]*)/
      CODED_DESCRIPTION = /\AB?(?<code>[0-9A-Z]{3})(?<description>.*)\z/m

      # ~20 to ~28 are the payment purpose, in order.
      PURPOSE_SUBFIELDS = ("20".."28").to_a.freeze

      # Structured remittance, as described in mBank's split payment note. /VAT/,
      # /IDC/ and /INV/ are required on a split payment, /IDP/ appears only on a
      # direct debit and /TXT/ is optional.
      #
      # Values contain slashes of their own — an invoice number is written
      # "FV 0002/2026" — so a tag ends where the next tag begins and never at the
      # next slash. The lookahead accepts any tag-shaped run rather than only the
      # five documented ones, so a tag the bank adds is captured whole instead of
      # being swallowed into the value before it.
      REMITTANCE_TAG = %r{/(?<tag>[A-Z]{2,4})/(?<value>.*?)(?=/[A-Z]{2,4}/|\z)}m

      # A decimal as the format writes it: comma separator, no thousands marker.
      DECIMAL = /\A\d{1,15},\d{0,2}\z/

      # Applied when a code is missing from OPERATION_CODES, which mBank's own
      # list is — it omits the split payment codes entirely. The descriptions are
      # formulaic enough for this to work on the 23 characters that survive
      # truncation: "PP/PRZELEW VAT WYCHODZĄ" is still recognisably a tax
      # transfer. Order matters, because "OPŁATA ZA PRZELEW ZEWNĘTRZNY" is a fee
      # and not a transfer.
      DESCRIPTION_RULES = [
        [/BLIK/, :blik],
        [/PROWIZJ|PROW\.|PROW /, :commission],
        [/OP[ŁL]ATA|OP[ŁL]\.|OPLATA|ABONAMENT|SK[ŁL]ADKA|UBEZPIECZ|ASSISTANCE|NNW /, :fee],
        [/ODSETK|ODSETE|OPROCENT/, :interest],
        [/GOT[ÓO]WK|BANKOMA|\bATM\b|WP[ŁL]ATA|WYP[ŁL]ATA|WYP[ŁL]AT\./, :cash],
        [/KART[AYĘĄ]|VISA|MASTERCARD/, :card],
        [/POLECENIE ZAP[ŁL]ATY|POL\.ZAP|P\. ZAP[ŁL]ATY/, :direct_debit],
        [/ZLECENI[AE] STA[ŁL]/, :standing_order],
        [/LOKAT|DEPOZYT/, :deposit],
        [/KREDYT|PO[ŻZ]YCZK|RATA |LEASING|WINDYKACJ|DEBET/, :loan],
        [/\bVAT\b/, :transfer_vat],
        [/PODATK|PODATEK|\bZUS\b|ORGAN POD/, :tax],
        [/WALUT|\bWAL\b|\bWAL\.|SEPA|ZAGRAN|SWIFT|DEWIZ/, :transfer_fx],
        [/PRZELEW W[ŁL]ASNY/, :transfer_own],
        [/PRZELEW WEWN|\bWEWN[ĘE]TRZN/, :transfer_internal],
        [/PRZELEW|PRZEKAZ|TRANSFER|PRZEL\./, :transfer],
        [/KOREKT|ANULOW|ANUL\.|STORNO|ZWROT|REKLAMACJ/, :correction]
      ].freeze

      # Recognised by structure, never by content: a three character code
      # followed by the ~00 subfield the bank always writes first.
      def self.recognises?(details)
        return false if details.nil?

        details.match?(/\A[0-9A-Z]{3}~00/)
      end

      def call(details, context)
        subfields = split_subfields(details)
        return blank_result(context).merge(title: details.to_s) unless subfields.key?("00")

        code, description = split_coded_description(subfields.fetch("00"))
        title = PURPOSE_SUBFIELDS.map { |tag| subfields[tag] }.join
        tags = remittance_tags(title)

        blank_result(context).merge(
          operation: resolve_operation(code, description),
          operation_code: code || context[:operation_code],
          operation_code_description: description,
          purpose_code: presence(tags["PURP"]),
          counterparty_name: join_wrapped(subfields, "32", "33"),
          counterparty_address: join_wrapped(subfields, "62", "63"),
          counterparty_iban: Normalize.iban(subfields["38"]),
          title: title,
          invoice_number: presence(tags["INV"]),
          payer_tax_id: presence(tags["IDC"]),
          mandate_reference: presence(tags["IDP"]),
          vat_money: to_money(tags["VAT"], context[:currency]),
          remittance_tags: tags,
          group_key: group_key(tags, context),
          parsed: true
        )
      end

      private

      def split_subfields(details)
        return {} if details.nil?

        body = details.sub(LEADING_CODE, "")
        body.scan(SUBFIELD).to_h
      end

      # ~00 is the code again, prefixed with a literal "B", then the bank's
      # description of it. The subfield is 27 characters wide, so the description
      # gets 23 and anything longer is cut mid-word.
      def split_coded_description(raw)
        match = CODED_DESCRIPTION.match(raw)
        return [nil, raw] if match.nil?

        [match[:code], match[:description]]
      end

      def resolve_operation(code, description)
        by_code = OPERATION_CODES[code]
        return by_code if by_code

        rule = DESCRIPTION_RULES.find { |pattern, _| pattern.match?(description.to_s.upcase) }
        rule ? rule.last : :unknown
      end

      # Concatenation with no separator, because the bank wrapped mid-word to get
      # here and any separator would land inside one.
      def join_wrapped(subfields, *tags)
        joined = tags.map { |tag| subfields[tag] }.join
        presence(joined)
      end

      # Values keep their own slashes — an invoice number is "FV 1/2026" — but not
      # the ones that separate one tag's value from the next. mBank writes
      # "/PURP/OTHR///ROC/..." where the value is "OTHR" and the rest is
      # punctuation. The whole field is still on the transaction verbatim as its
      # title, so nothing is lost by tidying the parsed form.
      def remittance_tags(title)
        title.to_s.scan(REMITTANCE_TAG).to_h { |tag, value| [tag, value.sub(%r{/+\z}, "")] }
      end

      def to_money(value, currency)
        return nil unless value&.match?(DECIMAL) && currency

        Money.new(amount: BigDecimal(value.tr(",", ".")), currency: currency)
      end

      # Legs of one economic event share a key.
      #
      # A split payment arrives as two entries: the gross amount credited, then
      # the tax portion debited to the holder's own tax account on the same day,
      # both quoting the same payer identifier and invoice number. On the
      # statement this was written against that pairs 120 entries into 60 groups
      # with nothing left ambiguous.
      #
      # Both the payer identifier and the invoice number are required. The
      # identifier alone would merge two unrelated payments from the same payer
      # on the same day, which is a worse error than not grouping at all.
      def group_key(tags, context)
        invoice = presence(tags["INV"])
        payer = presence(tags["IDC"])
        return nil if invoice.nil? || payer.nil?

        Digest::SHA256.hexdigest(
          ["gizbar", "group", "v1", context[:account_number], context[:date], payer, invoice].join("|")
        )
      end

      def presence(value)
        value.nil? || value.empty? ? nil : value
      end
    end
  end
end
