defmodule JSON.LD.UtilsTest do
  use ExUnit.Case
  doctest JSON.LD

  import JSON.LD.Utils

  describe "compact_iri_parts" do
    test "returns the prefix and suffix of a compact IRI" do
      assert compact_iri_parts("foo:bar") == ["foo", "bar"]
    end

    test "returns nil on absolute IRIs" do
      assert compact_iri_parts("http://example.com/") == nil
    end

    test "returns nil on blank nodes" do
      assert compact_iri_parts("_:bar") == nil
    end
  end

  describe "lossy" do
    test "raises in safe mode" do
      assert_raise JSON.LD.Error, "safe mode: Something is dropped", fn ->
        lossy("Something is dropped", %JSON.LD.Options{safe: true})
      end
    end

    test "does nothing and does not build the message without safe mode" do
      assert lossy(send(self(), :message_built), %JSON.LD.Options{}) == :ok
      refute_received :message_built
    end
  end
end
