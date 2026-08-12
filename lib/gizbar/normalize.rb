module Gizbar
  # Tidying for the verbatim text the contracts carry.
  #
  # Nothing in the parsing path calls any of this. Dialects hand back exactly what
  # the bank wrote, wrapping artefacts and all, because that is what makes the
  # stored data reproducible years later. Normalising is a consumer's decision —
  # usually a matching one — so it lives here, opt-in, tested against the same
  # fixtures as the dialects.
  #
  # Every method takes nil and returns nil, so they can be applied to fields the
  # format did not provide without a guard at each call site.
  module Normalize
    # Characters banks use as separators inside account numbers.
    IBAN_SEPARATORS = /[\s\-.]/

    # Two letters, two check digits, then up to 30 alphanumerics. Deliberately
    # only a shape test; {valid_iban?} does the arithmetic.
    IBAN_SHAPE = /\A[A-Z]{2}\d{2}[A-Z0-9]{1,30}\z/

    module_function

    # Collapse runs of whitespace and trim the ends.
    #
    # This is the safe normalisation: it only removes what fixed-width formats
    # add. It does not repair text the bank broke — mBank wrapping a name at 27
    # characters can drop the last letter of a word or leave a space inside one,
    # and no amount of whitespace handling gets that back.
    #
    # @param value [String, nil]
    # @return [String, nil]
    def text(value)
      return nil if value.nil?

      value.gsub(/\s+/, " ").strip
    end

    # Normalise a company or person name for comparison: whitespace collapsed,
    # trimmed, and case folded.
    #
    # Case folding is Unicode-aware, so "SPÓŁKA" and "spółka" fold together.
    #
    # @param value [String, nil]
    # @return [String, nil]
    def name(value)
      text(value)&.downcase
    end

    # Strip separators and upcase. Returns nil when the result could not be an
    # IBAN at all, so a degenerate field — mBank writes a bare "PL" when there is
    # no counterparty account — does not travel any further as if it were one.
    #
    # Shape only. Use {valid_iban?} when the check digits matter.
    #
    # @param value [String, nil]
    # @return [String, nil]
    def iban(value)
      return nil if value.nil?

      candidate = value.gsub(IBAN_SEPARATORS, "").upcase
      candidate.match?(IBAN_SHAPE) ? candidate : nil
    end

    # Whether the value is an IBAN whose check digits hold, by the ISO 13616
    # mod-97 rule.
    #
    # @param value [String, nil]
    # @return [Boolean]
    def valid_iban?(value)
      candidate = iban(value)
      return false if candidate.nil?

      rearranged = candidate[4..] + candidate[0, 4]
      digits = rearranged.each_char.map { |char| char.match?(/\d/) ? char : (char.ord - 55).to_s }.join
      digits.to_i % 97 == 1
    end

    # Strip separators and whitespace from a tax identifier.
    #
    # No validation: the field is shared by domestic and foreign identifiers, and
    # rejecting anything that fails a Polish NIP checksum would throw away
    # perfectly good foreign ones.
    #
    # @param value [String, nil]
    # @return [String, nil]
    def tax_id(value)
      return nil if value.nil?

      stripped = value.gsub(/[\s-]/, "").upcase
      stripped.empty? ? nil : stripped
    end
  end
end
