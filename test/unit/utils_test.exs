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
    test "raises the error of the drop with safe: true" do
      assert catch_error(lossy(:free_floating_scalar, %{value: 1}, %JSON.LD.Options{safe: true})) ==
               %JSON.LD.Error{
                 code: "safe mode",
                 message: "Free-floating scalar 1 is dropped"
               }
    end

    test "calls a handler with the drop and goes on" do
      handler = fn code, details -> send(self(), {code, details}) end

      assert lossy(:free_floating_scalar, %{value: 1}, %JSON.LD.Options{safe: handler}) == :ok
      assert_received {:free_floating_scalar, %{value: 1}}
    end

    test "does nothing and builds neither the code nor the details without the option" do
      assert lossy(send(self(), :code_built), send(self(), :details_built), %JSON.LD.Options{}) ==
               :ok

      refute_received :code_built
      refute_received :details_built
    end
  end
end
