require "test_helper"

class GenericTest < Minitest::Test
  def setup
    @dialect = Gizbar::Dialects.build(:generic)
  end

  def call(details)
    @dialect.call(details, operation_code: "TRF")
  end

  def test_hands_the_description_back_whole
    result = call("166?00GUTSCHRIFT?20EREF+INVOICE 42")

    assert_equal "166?00GUTSCHRIFT?20EREF+INVOICE 42", result[:title]
  end

  def test_removes_the_formats_line_wrapping
    result = call("166?00GUTSCHRIFT\n?20EREF+INVOICE 42\n?21SVWZ+RECHNUNG 42")

    assert_equal "166?00GUTSCHRIFT ?20EREF+INVOICE 42 ?21SVWZ+RECHNUNG 42", result[:title]
  end

  def test_interprets_nothing
    result = call("166?00GUTSCHRIFT?32MUSTERFIRMA GMBH?31DE02120300000000202051")

    assert_equal :unknown, result[:operation]
    assert_nil result[:counterparty_name]
    assert_nil result[:counterparty_iban]
    assert_nil result[:invoice_number]
    assert_empty result[:remittance_tags]
  end

  def test_keeps_the_operation_code_the_format_supplied
    assert_equal "TRF", call("anything")[:operation_code]
  end

  # This dialect makes no claim about structure, so it cannot fail to meet one.
  # unparsed_ratio exists to warn that a bank changed a format somebody had
  # decoded, and a fallback reporting failure on every entry would drown that.
  def test_does_not_count_itself_as_unparsed
    assert call("anything")[:parsed]
  end

  def test_handles_a_missing_description
    assert_equal "", call(nil)[:title]
  end

  # It is the fallback, so recognising anything would stop a real dialect from
  # being tried.
  def test_never_claims_a_description
    refute Gizbar::Dialects::Generic.recognises?("160~00B160PRZELEW WEWNĘTRZNY PRZY")
  end
end
