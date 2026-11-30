defmodule JSON.LD.SafeModeTest do
  use JSON.LD.Case, async: false

  @context %{
    "name" => "https://example.com/ns#name",
    "extra" => %{"@id" => "https://example.com/ns#extra", "@type" => "@id"},
    "contentMap" => %{"@id" => "https://example.com/ns#content", "@container" => "@language"}
  }

  @signed %{"@context" => @context, "@id" => "https://example.com/a", "name" => "signed text"}

  @signed_dataset Dataset.new(
                    {~I<https://example.com/a>, ~I<https://example.com/ns#name>, "signed text"}
                  )

  defp safe_mode_error(message), do: %JSON.LD.Error{code: "safe mode", message: message}

  # Asserts that the lossy default gives `expected` and that safe mode fails instead
  defp assert_dropped(input, expected, message, opts \\ []) do
    opts = Keyword.put_new(opts, :warn, :ignore)

    assert JSON.LD.to_rdf(input, opts) == expected

    assert_raise_json_ld_error "safe mode", message, fn ->
      JSON.LD.to_rdf(input, Keyword.put(opts, :safe, true))
    end
  end

  # The same for the expansion on its own
  defp assert_dropped_in_expansion(input, expected, message) do
    assert JSON.LD.expand(input, warn: :ignore) == expected

    assert_raise_json_ld_error "safe mode", message, fn ->
      JSON.LD.expand(input, warn: :ignore, safe: true)
    end
  end

  # Adds an entry to the signed document, under a key the context of the altered document
  # defines as given
  defp with_term(key, definition, value) do
    @signed
    |> Map.put("@context", Map.put(@context, key, definition))
    |> Map.put(key, value)
  end

  test "a document from which nothing is dropped is processed as without safe mode" do
    assert JSON.LD.to_rdf(@signed, safe: true) == @signed_dataset
    assert JSON.LD.to_rdf(@signed, safe: false) == @signed_dataset
    assert JSON.LD.to_rdf(@signed) == @signed_dataset
  end

  describe "a value of the option that is not a boolean" do
    @message ~s(Invalid value for the :safe option, expected a boolean: "true")

    test "is rejected by the API functions" do
      assert_raise ArgumentError, @message, fn -> JSON.LD.expand(@signed, safe: "true") end
      assert_raise ArgumentError, @message, fn -> JSON.LD.compact(@signed, %{}, safe: "true") end
      assert_raise ArgumentError, @message, fn -> JSON.LD.flatten(@signed, nil, safe: "true") end
      assert_raise ArgumentError, @message, fn -> JSON.LD.to_rdf(@signed, safe: "true") end
    end

    test "is rejected by the reader functions" do
      assert_raise ArgumentError, @message, fn ->
        JSON.LD.read_string(Jason.encode!(@signed), safe: "true")
      end
    end

    test "is rejected in an options struct" do
      assert_raise ArgumentError, @message, fn ->
        JSON.LD.to_rdf(@signed, %JSON.LD.Options{safe: "true"})
      end

      assert_raise ArgumentError, @message, fn ->
        JSON.LD.expand(@signed, %JSON.LD.Options{safe: "true"})
      end
    end
  end

  describe "additions to a signed document that leave its RDF unchanged" do
    test "a property that is not defined in the context" do
      @signed
      |> Map.put("summary", "added")
      |> assert_dropped(
        @signed_dataset,
        ~s(Property "summary" does not expand to an IRI and is dropped, with its value)
      )
    end

    test "a node reference that is not a valid IRI" do
      @signed
      |> Map.put("extra", "https://example.com/not a valid iri")
      |> assert_dropped(
        @signed_dataset,
        ~s(A value of "https://example.com/ns#extra" on "https://example.com/a" is not valid and is dropped)
      )
    end

    test "a value with a language tag that is not well-formed" do
      @signed
      |> Map.put("contentMap", %{"not a language tag" => "added"})
      |> assert_dropped(
        @signed_dataset,
        ~s(A value of "https://example.com/ns#content" on "https://example.com/a" is not valid and is dropped)
      )
    end

    # The context is not signed: it can make any key an alias of a keyword, under which
    # the algorithms then drop free-floating values.
    test "a string under an alias of @graph" do
      "summary"
      |> with_term("@graph", "added")
      |> assert_dropped(@signed_dataset, ~s(Free-floating scalar "added" is dropped))
    end

    test "a node reference under an alias of @graph" do
      "summary"
      |> with_term("@graph", %{"@id" => "https://example.com/added"})
      |> assert_dropped(
        @signed_dataset,
        ~s(Free-floating node object with only @id is dropped: %{"@id" => "https://example.com/added"})
      )
    end

    test "a string under an alias of @included" do
      "summary"
      |> with_term("@included", ["added"])
      |> assert_dropped(@signed_dataset, ~s(Free-floating scalar "added" is dropped))
    end

    test "a node reference under an alias of @included" do
      "summary"
      |> with_term("@included", [%{"@id" => "https://example.com/added"}])
      |> assert_dropped(
        @signed_dataset,
        ~s(Free-floating node object with only @id is dropped: %{"@id" => "https://example.com/added"})
      )
    end

    test "a node reference with an empty entry under an alias of @graph" do
      "summary"
      |> with_term("@graph", %{"@id" => "https://example.com/added", "@type" => []})
      |> assert_dropped(
        @signed_dataset,
        ~s(Node "https://example.com/added" is not part of any statement and is dropped)
      )
    end

    test "a key without a value in a language, index, id or type map" do
      for {container, key, value} <- [
            {"@language", "added", nil},
            {"@language", "added", []},
            {"@index", "added", []},
            {"@id", "https://example.com/added", nil},
            {"@type", "https://example.com/Added", []}
          ] do
        "summary"
        |> with_term(
          %{"@id" => "https://example.com/ns#summary", "@container" => container},
          %{key => value}
        )
        |> assert_dropped(
          @signed_dataset,
          ~s(Key #{inspect(key)} of the map "summary" has no value and is dropped)
        )
      end
    end

    test "strings under an alias of @list" do
      "summary"
      |> with_term("@list", ["added"])
      |> assert_dropped(@signed_dataset, ~s(Free-floating list is dropped: ["added"]))
    end
  end

  describe "expansion" do
    test "a property that does not expand to an IRI" do
      input = Map.put(@signed, "summary", "added")

      assert JSON.LD.expand(input) == JSON.LD.expand(@signed)

      assert_raise_json_ld_error "safe mode",
                                 ~s(Property "summary" does not expand to an IRI and is dropped, with its value),
                                 fn -> JSON.LD.expand(input, safe: true) end
    end

    test "a term that the context maps to null" do
      input = %{"@context" => %{"summary" => nil}, "summary" => "added"}

      assert JSON.LD.expand(input) == []

      assert_raise_json_ld_error "safe mode",
                                 ~s(Property "summary" does not expand to an IRI and is dropped, with its value),
                                 fn -> JSON.LD.expand(input, safe: true) end
    end

    test "a free-floating scalar" do
      message = ~s(Free-floating scalar "added" is dropped)

      assert_dropped_in_expansion(["added"], [], message)
      assert_dropped_in_expansion(%{"@graph" => ["added"]}, [], message)
      assert_dropped_in_expansion(%{"@included" => ["added"]}, [%{"@included" => []}], message)
      assert_dropped_in_expansion(%{"@graph" => [1]}, [], "Free-floating scalar 1 is dropped")
    end

    test "a free-floating list" do
      assert_dropped_in_expansion(
        %{"@list" => ["added"]},
        [],
        ~s(Free-floating list is dropped: ["added"])
      )

      assert_dropped_in_expansion(
        %{"@graph" => [%{"@list" => ["added"]}]},
        [],
        ~s(Free-floating list is dropped: ["added"])
      )
    end

    test "a free-floating value object" do
      assert_dropped_in_expansion(
        %{"@graph" => [%{"@value" => "added"}]},
        [],
        ~s(Free-floating value is dropped: %{"@value" => "added"})
      )
    end

    test "a free-floating node object with only @id" do
      message =
        ~s(Free-floating node object with only @id is dropped: %{"@id" => "http://example.com/added"})

      input = %{"@id" => "http://example.com/added"}

      assert_dropped_in_expansion(input, [], message)
      assert_dropped_in_expansion(%{"@graph" => [input]}, [], message)
      assert_dropped_in_expansion(%{"@included" => [input]}, [%{"@included" => []}], message)
    end

    test "an object with only @language" do
      assert_dropped_in_expansion(
        %{"http://example.com/p" => %{"@language" => "en"}},
        [],
        ~s(Object with only @language is dropped: %{"@language" => "en"})
      )
    end

    test "a value object without a value, but with other entries" do
      assert_dropped_in_expansion(
        %{"http://example.com/p" => %{"@value" => nil, "@language" => "en"}},
        [],
        ~s(Value object without a value is dropped: %{"@language" => "en", "@value" => nil})
      )

      assert_dropped_in_expansion(
        %{"http://example.com/p" => %{"@value" => nil, "@type" => "http://example.com/t"}},
        [],
        ~s(Value object without a value is dropped: %{"@type" => "http://example.com/t", "@value" => nil})
      )
    end

    test "a key of a map without a value" do
      context = %{
        "label" => %{"@id" => "http://example.com/label", "@container" => "@language"},
        "indexed" => %{"@id" => "http://example.com/indexed", "@container" => "@index"}
      }

      assert_dropped_in_expansion(
        %{"@context" => context, "label" => %{"en" => "label", "de" => nil}},
        [%{"http://example.com/label" => [%{"@value" => "label", "@language" => "en"}]}],
        ~s(Key "de" of the map "label" has no value and is dropped)
      )

      assert_dropped_in_expansion(
        %{"@context" => context, "indexed" => %{"a" => "value", "b" => []}},
        [%{"http://example.com/indexed" => [%{"@value" => "value", "@index" => "a"}]}],
        ~s(Key "b" of the map "indexed" has no value and is dropped)
      )
    end

    test "the value of a keyword that is not processed in a node object" do
      assert_dropped_in_expansion(
        %{"@context" => %{"summary" => "@vocab"}, "summary" => "added"},
        [%{"@vocab" => nil}],
        ~s(Keyword @vocab is not processed here and its value is dropped: "added")
      )

      assert_dropped_in_expansion(
        %{"@id" => "http://example.com/s", "@default" => "added"},
        [%{"@id" => "http://example.com/s", "@default" => nil}],
        ~s(Keyword @default is not processed here and its value is dropped: "added")
      )
    end

    test "null and empty values are dropped without an error" do
      for input <- [
            %{"http://example.com/p" => nil},
            %{"http://example.com/p" => %{"@value" => nil}},
            %{"@graph" => []},
            %{"@graph" => [nil]},
            %{"@graph" => [%{}]},
            %{"@graph" => [%{"@list" => []}]},
            %{"@included" => []},
            [],
            [nil],
            %{}
          ] do
        assert JSON.LD.expand(input, safe: true) == JSON.LD.expand(input)
      end

      assert JSON.LD.expand(%{"http://example.com/p" => []}, safe: true) ==
               [%{"http://example.com/p" => []}]
    end
  end

  describe "conversion to RDF" do
    test "a graph name that is not a valid IRI" do
      # The node with the name of the graph is dropped too. It lies in a graph that is
      # processed after the misnamed one, so that the graph name is reported first.
      %{
        "@id" => "http://example.com/z",
        "@graph" => [
          %{
            "@id" => "http://example.com/a b",
            "@graph" => [%{"@id" => "http://example.com/s", "http://example.com/p" => "o"}]
          }
        ]
      }
      |> assert_dropped(
        Dataset.new(),
        ~s(Graph "http://example.com/a b" is not a valid IRI and is dropped)
      )
    end

    test "a node whose identifier is not a valid IRI" do
      %{"@id" => "http://example.com/a b", "http://example.com/p" => "o"}
      |> assert_dropped(
        Dataset.new(),
        ~s(Node "http://example.com/a b" is not a valid IRI and is dropped)
      )
    end

    test "a type that is not a valid IRI" do
      %{
        "@id" => "http://example.com/s",
        "@type" => ["http://example.com/T", "http://example.com/a b"]
      }
      |> assert_dropped(
        Dataset.new({~I<http://example.com/s>, RDF.type(), ~I<http://example.com/T>}),
        ~s(A type of "http://example.com/s" is not a valid IRI and is dropped)
      )
    end

    test "a property that is not a valid IRI" do
      %{"@id" => "http://example.com/s", "http://example.com/a b" => "o"}
      |> assert_dropped(
        Dataset.new(),
        ~s(Property "http://example.com/a b" is not a valid IRI and is dropped)
      )
    end

    test "a value with a language tag that is not well-formed" do
      %{
        "@id" => "http://example.com/s",
        "http://example.com/p" => %{"@value" => "o", "@language" => "not a language tag"}
      }
      |> assert_dropped(
        Dataset.new(),
        ~s(A value of "http://example.com/p" on "http://example.com/s" is not valid and is dropped)
      )
    end

    test "a list item with a language tag that is not well-formed" do
      %{
        "@id" => "http://example.com/s",
        "http://example.com/p" => %{
          "@list" => ["first", %{"@value" => "o", "@language" => "not a language tag"}]
        }
      }
      |> assert_dropped(
        Dataset.new([
          {~I<http://example.com/s>, ~I<http://example.com/p>, ~B<b0>},
          {~B<b0>, RDF.first(), "first"},
          {~B<b0>, RDF.rest(), ~B<b1>},
          {~B<b1>, RDF.rest(), RDF.nil()}
        ]),
        ~s(A list item is not valid and is dropped: %{"@language" => "not a language tag", "@value" => "o"})
      )
    end

    test "a base direction when the :rdf_direction option is not set" do
      input = %{
        "@id" => "http://example.com/s",
        "http://example.com/p" => %{"@value" => "o", "@language" => "ar", "@direction" => "rtl"}
      }

      assert_dropped(
        input,
        Dataset.new({~I<http://example.com/s>, ~I<http://example.com/p>, ~L"o"ar}),
        "The base direction of a value is dropped, as the :rdf_direction option is not set: " <>
          ~s(%{"@direction" => "rtl", "@language" => "ar", "@value" => "o"})
      )

      assert JSON.LD.to_rdf(input, rdf_direction: "i18n-datatype", safe: true) ==
               Dataset.new(
                 {~I<http://example.com/s>, ~I<http://example.com/p>,
                  RDF.literal("o", datatype: "https://www.w3.org/ns/i18n#ar_rtl")}
               )
    end

    test "a blank node as property" do
      input = %{"@id" => "http://example.com/s", "_:p" => "o"}

      assert_dropped(
        input,
        Dataset.new(),
        ~s(Property "_:b0" is a blank node and is dropped, as the :produce_generalized_rdf option is false),
        produce_generalized_rdf: false
      )

      # generalized RDF is not supported, so that the property is dropped in any case
      assert_dropped(
        input,
        Dataset.new(),
        ~s(Property "_:b0" is not a valid IRI and is dropped)
      )
    end

    test "a node that is not part of any statement" do
      message = ~s(Node "http://example.com/added" is not part of any statement and is dropped)

      for entry <- [%{"@type" => []}, %{"http://example.com/p" => []}, %{"@graph" => []}] do
        %{"@id" => "http://example.com/added"}
        |> Map.merge(entry)
        |> assert_dropped(Dataset.new(), message)
      end
    end

    test "a node in a graph that is not part of any statement of this graph" do
      %{
        "@context" => %{"p" => %{"@id" => "http://example.com/p", "@container" => "@graph"}},
        "@id" => "http://example.com/s",
        "p" => %{"@id" => "http://example.com/added"}
      }
      |> assert_dropped(
        Dataset.new({~I<http://example.com/s>, ~I<http://example.com/p>, ~B<b0>}),
        ~s(Node "http://example.com/added" is not part of any statement and is dropped)
      )
    end

    test "nodes that are only referred to and nodes that only name a graph are kept" do
      input = %{
        "@id" => "http://example.com/g",
        "@graph" => [
          %{
            "@id" => "http://example.com/s",
            "http://example.com/p" => [
              %{"@id" => "http://example.com/o"},
              %{"@list" => [%{"@id" => "http://example.com/item"}]}
            ]
          }
        ]
      }

      assert JSON.LD.to_rdf(input, safe: true) == JSON.LD.to_rdf(input)
      assert JSON.LD.to_rdf(input) |> Dataset.statement_count() == 4
    end
  end

  describe "reader functions" do
    test "return the error" do
      input = Jason.encode!(Map.put(@signed, "summary", "added"))

      assert JSON.LD.read_string(input) == {:ok, @signed_dataset}

      assert JSON.LD.read_string(input, safe: true) ==
               {:error,
                safe_mode_error(
                  ~s(Property "summary" does not expand to an IRI and is dropped, with its value)
                )}
    end

    test "return the error for a document consisting of a scalar" do
      assert JSON.LD.read_string(~s("added")) == {:ok, Dataset.new()}

      assert JSON.LD.read_string(~s("added"), safe: true) ==
               {:error, safe_mode_error(~s(Free-floating scalar "added" is dropped))}
    end

    test "raise the error in their bang variant" do
      input = Jason.encode!(Map.put(@signed, "summary", "added"))

      assert_raise_json_ld_error "safe mode", fn -> JSON.LD.read_string!(input, safe: true) end
    end
  end
end
