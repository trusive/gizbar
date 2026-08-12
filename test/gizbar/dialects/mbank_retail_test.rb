require "test_helper"

class MbankRetailTest < Minitest::Test
  ACCOUNT = "PL2210000001000000000000000001".freeze

  def setup
    @dialect = Gizbar::Dialects.build(:mbank_retail)
  end

  def call(details, **context)
    defaults = { account_number: ACCOUNT, date: Date.new(2026, 7, 1), currency: "PLN" }
    @dialect.call(details, defaults.merge(context))
  end

  def test_recognises_its_own_shape
    assert Gizbar::Dialects::MbankRetail.recognises?("160~00B160PRZELEW WEWNĘTRZNY PRZY~20FV 1/2026")
  end

  # The German convention uses the same subfield numbers with different meanings
  # and a question mark instead of a tilde. Detection has to tell them apart or
  # the wrong dialect reads an account number as payment purpose.
  def test_does_not_recognise_the_german_convention
    refute Gizbar::Dialects::MbankRetail.recognises?("166?00GUTSCHRIFT?20EREF+INVOICE 42")
  end

  def test_does_not_recognise_the_bare_code_the_bank_writes_first
    refute Gizbar::Dialects::MbankRetail.recognises?("160")
  end

  def test_reads_the_operation_code_and_its_truncated_description
    result = call("160~00B160PRZELEW WEWNĘTRZNY PRZY~34160")

    assert_equal "160", result[:operation_code]
    assert_equal "PRZELEW WEWNĘTRZNY PRZY", result[:operation_code_description]
    assert_equal :transfer_internal, result[:operation]
    assert result[:parsed]
  end

  # The codes for split payment are absent from mBank's own published list, and
  # they cover almost half of a real statement. Classifying from the description
  # is what keeps them from all becoming :unknown.
  def test_classifies_a_code_the_published_list_omits
    result = call("D95~00BD95PP/PRZELEW VAT WYCHODZĄ~34D95")

    assert_equal "D95", result[:operation_code]
    assert_equal :transfer_vat, result[:operation]
  end

  def test_falls_back_to_unknown_rather_than_raising
    result = call("ZZZ~00BZZZCOŚ ZUPEŁNIE NOWEGO~34ZZZ")

    assert_equal :unknown, result[:operation]
    assert_equal "ZZZ", result[:operation_code]
    assert result[:parsed]
  end

  def test_joins_the_purpose_subfields_without_a_separator
    details = "150~00B150PRZELEW ZEWNĘTRZNY PRZY~20FAKTURA NR FV 0004/2026~21~22"

    assert_equal "FAKTURA NR FV 0004/2026", call(details)[:title]
  end

  # The bank wraps at 27 characters without regard for words, so the halves are
  # concatenated. Joining with a space — which is what a parser written for the
  # German convention does, because there the subfields are separate lines —
  # would put one inside a word.
  def test_joins_a_wrapped_name_without_a_separator
    details = "150~00B150X~32DANE TESTOWE SPÓŁKA Z OGRAN~33ICZONĄ ODPOWIEDZIALNOŚCIĄ"

    assert_equal "DANE TESTOWE SPÓŁKA Z OGRANICZONĄ ODPOWIEDZIALNOŚCIĄ",
                 call(details)[:counterparty_name]
  end

  def test_takes_the_counterparty_account_from_the_iban_subfield
    details = "150~00B150X~38PL6510000002000000000000000011"

    assert_equal "PL6510000002000000000000000011", call(details)[:counterparty_iban]
  end

  # A fee has no counterparty and an inbound foreign transfer often has no
  # account, and in both cases mBank writes the country code on its own.
  def test_treats_a_bare_country_code_as_no_account
    assert_nil call("222~00B222PRZELEW WALUTOWY PRZYCH~38PL")[:counterparty_iban]
  end

  def test_reads_structured_remittance
    details = "D23~00BD23PP/PRZELEW WEWNĘTRZNY P~20/VAT/236,24/IDC/1234567890/INV/" \
              "~21FV 0002/2026"
    result = call(details)

    assert_equal "FV 0002/2026", result[:invoice_number]
    assert_equal "1234567890", result[:payer_tax_id]
    assert_equal money("236.24"), result[:vat_money]
  end

  # An invoice number contains a slash of its own, so a tag has to end where the
  # next tag begins. Splitting on slashes turns "FV 0003/2026" into two.
  def test_a_tag_value_may_contain_slashes
    details = "D50~00BD50X~20/VAT/460,00/IDC/9876543210/INV/FV 0003/2026/TXT/FV 0003/2026"
    result = call(details)

    assert_equal "FV 0003/2026", result[:invoice_number]
    assert_equal "FV 0003/2026", result[:remittance_tags].fetch("TXT")
  end

  # Tags the contract has no field for are still captured, so a tag the bank
  # starts sending is a thing to notice rather than a thing that was lost.
  def test_keeps_tags_it_has_no_field_for
    details = "222~00B222PRZELEW WALUTOWY PRZYCH~20/PURP/OTHR///ROC/5550001111///URI/FV 0006/2026"
    result = call(details)

    assert_equal "FV 0006/2026", result[:remittance_tags].fetch("URI")
    assert_nil result[:invoice_number]
  end

  # Split payment details turn up on ordinary incoming transfers too, where the
  # payer sent them but no tax was moved. The tax amount is the optional part.
  def test_structured_remittance_without_a_tax_amount
    result = call("150~00B150X~20/IDC/1234567890/INV/FV 0005/2026")

    assert_equal "FV 0005/2026", result[:invoice_number]
    assert_nil result[:vat_money]
  end

  def test_groups_on_the_payer_and_the_invoice
    details = "~20/VAT/236,24/IDC/1234567890/INV/FV 0002/2026"
    gross = call("D23~00BD23X#{details}")
    tax = call("D95~00BD95X#{details}")

    refute_nil gross[:group_key]
    assert_equal gross[:group_key], tax[:group_key]
  end

  def test_does_not_group_a_different_invoice
    first = call("D23~00BD23X~20/VAT/10,00/IDC/1234567890/INV/FV 1/2026")
    second = call("D23~00BD23X~20/VAT/10,00/IDC/1234567890/INV/FV 2/2026")

    refute_equal first[:group_key], second[:group_key]
  end

  # The payer's identifier on its own would merge two unrelated payments from
  # the same payer on the same day, which is worse than not grouping.
  def test_does_not_group_on_the_payer_alone
    assert_nil call("150~00B150X~20/IDC/1234567890/TXT/FV 0008/2026")[:group_key]
  end

  def test_does_not_group_entries_from_different_accounts
    details = "D23~00BD23X~20/VAT/10,00/IDC/1234567890/INV/FV 1/2026"

    refute_equal call(details)[:group_key],
                 call(details, account_number: "PL9210000001000000000000000002")[:group_key]
  end

  # The description is written twice and the first copy is the bare code. If a
  # parser ever hands that one over, it has to say so rather than return an
  # entry that merely looks empty.
  def test_reports_a_description_it_cannot_decompose
    result = call("160")

    refute result[:parsed]
    assert_equal "160", result[:title]
  end

  def test_reports_a_missing_description
    result = call(nil)

    refute result[:parsed]
    assert_equal "", result[:title]
  end

  # A tag's own slashes belong to its value; the ones strung between tags do
  # not. mBank writes "/PURP/OTHR///ROC/..." where the purpose is "OTHR".
  def test_separator_slashes_are_not_part_of_a_value
    details = "222~00B222PRZELEW WALUTOWY PRZYCH~20/PURP/OTHR///ROC/5550001111///URI/FV 0006/2026"
    result = call(details)

    assert_equal "OTHR", result[:purpose_code]
    assert_equal "5550001111", result[:remittance_tags].fetch("ROC")
  end

  # /IDP/ appears only on a direct debit, which the statement this was written
  # against contains none of. The path exists so that the first one does not
  # arrive as an unmapped tag.
  def test_reads_a_direct_debit_mandate
    result = call("150~00B150X~20/VAT/10,00/IDC/1234567890/INV/FV 0001/2026/IDP/MANDATE-0001")

    assert_equal "MANDATE-0001", result[:mandate_reference]
  end

  def test_has_no_mandate_when_the_payment_is_not_a_direct_debit
    assert_nil call("150~00B150X~20/IDC/1234567890/INV/FV 0005/2026")[:mandate_reference]
  end
end
