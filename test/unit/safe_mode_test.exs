defmodule JSON.LD.SafeModeTest do
  use JSON.LD.Case, async: false

  doctest JSON.LD.SafeMode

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

  # Runs `fun` with a handler and returns its result with the drops the handler was called
  # with, in their order
  defp handled(fun) do
    test = self()
    ref = make_ref()
    result = fun.(fn code, details -> send(test, {ref, code, details}) end)

    {result, received(ref)}
  end

  defp received(ref) do
    receive do
      {^ref, code, details} -> [{code, details} | received(ref)]
    after
      0 -> []
    end
  end

  # Asserts for a document from which `drops` are dropped that
  # - the lossy default gives `expected`,
  # - `safe: true` fails on the first of the drops, with `message`, and
  # - a handler is called with the drops, while the result stays `expected`
  defp assert_dropped(input, expected, drops, message, opts \\ []) do
    opts = Keyword.put_new(opts, :warn, :ignore)
    drops = List.wrap(drops)

    assert JSON.LD.to_rdf(input, opts) == expected

    assert catch_error(JSON.LD.to_rdf(input, Keyword.put(opts, :safe, true))) ==
             safe_mode_error(message)

    assert handled(&JSON.LD.to_rdf(input, Keyword.put(opts, :safe, &1))) == {expected, drops}
  end

  # The same for the expansion on its own
  defp assert_dropped_in_expansion(input, expected, drops, message) do
    drops = List.wrap(drops)

    assert JSON.LD.expand(input, warn: :ignore) == expected

    assert catch_error(JSON.LD.expand(input, warn: :ignore, safe: true)) ==
             safe_mode_error(message)

    assert handled(&JSON.LD.expand(input, warn: :ignore, safe: &1)) == {expected, drops}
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

  describe "a value of the option that is neither a boolean nor a function of arity 2" do
    @message ~s(Invalid value for the :safe option, expected a boolean or a function of arity 2: "true")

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

    test "is rejected as a function of another arity" do
      assert_raise ArgumentError, ~r/expected a boolean or a function of arity 2/, fn ->
        JSON.LD.to_rdf(@signed, safe: fn _code -> :ok end)
      end
    end
  end

  describe "a handler" do
    @added @signed
           |> Map.put("summary", "added")
           |> Map.put("_:b", "added")
           |> Map.put("contentMap", %{"not a language tag" => "added"})

    @invalid_property {:invalid_property, %{property: "summary", expanded_property: "summary"}}

    test "is called with every drop in the order of processing, which goes on" do
      assert handled(&JSON.LD.to_rdf(@added, warn: :ignore, safe: &1)) ==
               {@signed_dataset,
                [
                  {:blank_node_predicate, %{property: "_:b", path: ["_:b"]}},
                  @invalid_property,
                  {:invalid_language_value,
                   %{
                     subject: "https://example.com/a",
                     property: "https://example.com/ns#content",
                     value: %{"@value" => "added", "@language" => "not a language tag"}
                   }}
                ]}
    end

    test "is called by all API functions and by the reader functions" do
      input = Map.put(@signed, "summary", "added")

      for fun <- [
            &JSON.LD.expand(input, safe: &1),
            &JSON.LD.compact(input, %{}, safe: &1),
            &JSON.LD.flatten(input, nil, safe: &1),
            &JSON.LD.to_rdf(input, safe: &1),
            &JSON.LD.to_rdf(input, %JSON.LD.Options{safe: &1}),
            &JSON.LD.read_string(Jason.encode!(input), safe: &1)
          ] do
        assert {_result, [@invalid_property]} = handled(fun)
      end
    end

    test "delegates to JSON.LD.SafeMode.fail/2 what it does not handle itself" do
      handler = fn
        :blank_node_predicate, _details -> :ok
        code, details -> JSON.LD.SafeMode.fail(code, details)
      end

      assert JSON.LD.to_rdf(Map.put(@signed, "_:b", "added"), safe: handler) == @signed_dataset

      assert catch_error(JSON.LD.to_rdf(@added, warn: :ignore, safe: handler)) ==
               safe_mode_error(
                 ~s(Property "summary" does not expand to an IRI and is dropped, with its value)
               )
    end

    test "ends processing with the exception it raises" do
      assert_raise RuntimeError, "blank_node_predicate", fn ->
        JSON.LD.to_rdf(@added,
          warn: :ignore,
          safe: fn code, _details -> raise to_string(code) end
        )
      end
    end
  end

  # A caller that goes on with the document as received can take out what is not signed,
  # where it is, by the path.
  describe "the path of a blank node as property" do
    @vocab_context Map.merge(@context, %{
                     "@vocab" => "_:",
                     "object" => "https://example.com/ns#object",
                     "tag" => "https://example.com/ns#tag",
                     "items" => %{
                       "@id" => "https://example.com/ns#items",
                       "@container" => "@index"
                     },
                     "meta" => "@nest"
                   })

    @nested @signed
            |> Map.put("@context", @vocab_context)
            |> Map.put("nickname", "added")
            |> Map.put("object", %{
              "@id" => "https://example.com/o",
              "tag" => [%{"name" => "tag"}, %{"name" => "tag", "nickname" => "added"}]
            })

    test "leads from the top of the document to the key, through objects and arrays" do
      assert {_, drops} = handled(&JSON.LD.to_rdf(@nested, safe: &1))

      assert drops == [
               {:blank_node_predicate, %{property: "_:nickname", path: ["nickname"]}},
               {:blank_node_predicate,
                %{property: "_:nickname", path: ["object", "tag", 1, "nickname"]}}
             ]
    end

    test "goes through the keys of a map and through a nest" do
      input =
        @signed
        |> Map.put("@context", @vocab_context)
        |> Map.put("items", %{"first" => %{"name" => "item", "nickname" => "added"}})
        |> Map.put("meta", %{"nickname" => "added"})

      assert {_, drops} = handled(&JSON.LD.to_rdf(input, safe: &1))

      assert Enum.sort(drops) == [
               {:blank_node_predicate,
                %{property: "_:nickname", path: ["items", "first", "nickname"]}},
               {:blank_node_predicate, %{property: "_:nickname", path: ["meta", "nickname"]}}
             ]
    end

    # The index property is expanded where the map is, with a `@vocab` that can differ
    # from the one its term was defined with.
    test "leads to the key of a map whose index property is a blank node" do
      context = [
        Map.merge(@context, %{
          "@vocab" => "https://example.com/ns#",
          "items" => %{"@container" => "@index", "@index" => "nickname"}
        }),
        %{"@vocab" => "_:"}
      ]

      @signed
      |> Map.put("@context", context)
      |> Map.put("items", %{"added" => %{"@id" => "https://example.com/o"}})
      |> assert_dropped(
        Dataset.add(
          @signed_dataset,
          {~I<https://example.com/a>, ~I<https://example.com/ns#items>, ~I<https://example.com/o>}
        ),
        {:blank_node_predicate, %{property: "_:nickname", path: ["items", "added"]}},
        ~s(Property "_:nickname" is a blank node and is dropped)
      )
    end

    test "is not reported for a key with a null value, which is not a property" do
      input = @signed |> Map.put("@context", @vocab_context) |> Map.put("nickname", nil)

      assert handled(&JSON.LD.to_rdf(input, safe: &1)) == {@signed_dataset, []}
      assert JSON.LD.to_rdf(input, safe: true) == @signed_dataset
    end

    test "is not reported by the expansion alone, which keeps the property" do
      assert {expanded, []} = handled(&JSON.LD.expand(@nested, safe: &1))
      assert [%{"_:nickname" => _}] = expanded
    end

    test "leaves safe: true as it was" do
      assert catch_error(JSON.LD.to_rdf(@nested, safe: true)) ==
               safe_mode_error(~s(Property "_:nickname" is a blank node and is dropped))
    end
  end

  describe "additions to a signed document that leave its RDF unchanged" do
    test "a property that is not defined in the context" do
      @signed
      |> Map.put("summary", "added")
      |> assert_dropped(
        @signed_dataset,
        {:invalid_property, %{property: "summary", expanded_property: "summary"}},
        ~s(Property "summary" does not expand to an IRI and is dropped, with its value)
      )
    end

    test "a node reference that is not a valid IRI" do
      # The node map has an entry for the node that is referred to, which is dropped too.
      @signed
      |> Map.put("extra", "https://example.com/not a valid iri")
      |> assert_dropped(
        @signed_dataset,
        [
          {:relative_object_reference,
           %{
             subject: "https://example.com/a",
             property: "https://example.com/ns#extra",
             value: %{"@id" => "https://example.com/not a valid iri"}
           }},
          {:relative_subject_reference, %{subject: "https://example.com/not a valid iri"}}
        ],
        ~s(A value of "https://example.com/ns#extra" on "https://example.com/a" is not valid and is dropped)
      )
    end

    test "a value with a language tag that is not well-formed" do
      @signed
      |> Map.put("contentMap", %{"not a language tag" => "added"})
      |> assert_dropped(
        @signed_dataset,
        {:invalid_language_value,
         %{
           subject: "https://example.com/a",
           property: "https://example.com/ns#content",
           value: %{"@value" => "added", "@language" => "not a language tag"}
         }},
        ~s(A value of "https://example.com/ns#content" on "https://example.com/a" is not valid and is dropped)
      )
    end

    # The context is not signed: it can make any key an alias of a keyword, under which
    # the algorithms then drop free-floating values.
    test "a string under an alias of @graph" do
      "summary"
      |> with_term("@graph", "added")
      |> assert_dropped(
        @signed_dataset,
        {:free_floating_scalar, %{value: "added"}},
        ~s(Free-floating scalar "added" is dropped)
      )
    end

    test "a node reference under an alias of @graph" do
      "summary"
      |> with_term("@graph", %{"@id" => "https://example.com/added"})
      |> assert_dropped(
        @signed_dataset,
        {:free_floating_node, %{value: %{"@id" => "https://example.com/added"}}},
        ~s(Free-floating node object with only @id is dropped: %{"@id" => "https://example.com/added"})
      )
    end

    test "a string under an alias of @included" do
      "summary"
      |> with_term("@included", ["added"])
      |> assert_dropped(
        @signed_dataset,
        {:free_floating_scalar, %{value: "added"}},
        ~s(Free-floating scalar "added" is dropped)
      )
    end

    test "a node reference under an alias of @included" do
      "summary"
      |> with_term("@included", [%{"@id" => "https://example.com/added"}])
      |> assert_dropped(
        @signed_dataset,
        {:free_floating_node, %{value: %{"@id" => "https://example.com/added"}}},
        ~s(Free-floating node object with only @id is dropped: %{"@id" => "https://example.com/added"})
      )
    end

    test "a node reference with an empty entry under an alias of @graph" do
      "summary"
      |> with_term("@graph", %{"@id" => "https://example.com/added", "@type" => []})
      |> assert_dropped(
        @signed_dataset,
        {:node_without_statement, %{subject: "https://example.com/added"}},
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
          {:map_key_without_value, %{key: key, property: "summary"}},
          ~s(Key #{inspect(key)} of the map "summary" has no value and is dropped)
        )
      end
    end

    test "strings under an alias of @list" do
      "summary"
      |> with_term("@list", ["added"])
      |> assert_dropped(
        @signed_dataset,
        {:free_floating_list, %{value: %{"@list" => ["added"]}}},
        ~s(Free-floating list is dropped: ["added"])
      )
    end

    # The ActivityStreams context maps the vocabulary to blank nodes in this way.
    test "a term that is not defined under a vocabulary mapping of blank nodes" do
      @signed
      |> Map.put("@context", [@context, %{"@vocab" => "_:"}])
      |> Map.put("summary", "added")
      |> assert_dropped(
        @signed_dataset,
        {:blank_node_predicate, %{property: "_:summary", path: ["summary"]}},
        ~s(Property "_:summary" is a blank node and is dropped)
      )
    end
  end

  describe "expansion" do
    test "a property that does not expand to an IRI" do
      @signed
      |> Map.put("summary", "added")
      |> assert_dropped_in_expansion(
        JSON.LD.expand(@signed),
        {:invalid_property, %{property: "summary", expanded_property: "summary"}},
        ~s(Property "summary" does not expand to an IRI and is dropped, with its value)
      )
    end

    test "a term that the context maps to null" do
      assert_dropped_in_expansion(
        %{"@context" => %{"summary" => nil}, "summary" => "added"},
        [],
        {:invalid_property, %{property: "summary", expanded_property: nil}},
        ~s(Property "summary" does not expand to an IRI and is dropped, with its value)
      )
    end

    test "a free-floating scalar" do
      drop = {:free_floating_scalar, %{value: "added"}}
      message = ~s(Free-floating scalar "added" is dropped)

      assert_dropped_in_expansion(["added"], [], drop, message)
      assert_dropped_in_expansion(%{"@graph" => ["added"]}, [], drop, message)

      assert_dropped_in_expansion(
        %{"@included" => ["added"]},
        [%{"@included" => []}],
        drop,
        message
      )

      assert_dropped_in_expansion(
        %{"@graph" => [1]},
        [],
        {:free_floating_scalar, %{value: 1}},
        "Free-floating scalar 1 is dropped"
      )
    end

    test "a free-floating list" do
      drop = {:free_floating_list, %{value: %{"@list" => ["added"]}}}
      message = ~s(Free-floating list is dropped: ["added"])

      assert_dropped_in_expansion(%{"@list" => ["added"]}, [], drop, message)
      assert_dropped_in_expansion(%{"@graph" => [%{"@list" => ["added"]}]}, [], drop, message)
    end

    test "a free-floating value object" do
      assert_dropped_in_expansion(
        %{"@graph" => [%{"@value" => "added"}]},
        [],
        {:free_floating_value, %{value: %{"@value" => "added"}}},
        ~s(Free-floating value is dropped: %{"@value" => "added"})
      )
    end

    test "a free-floating node object with only @id" do
      input = %{"@id" => "http://example.com/added"}
      drop = {:free_floating_node, %{value: input}}

      message =
        ~s(Free-floating node object with only @id is dropped: %{"@id" => "http://example.com/added"})

      assert_dropped_in_expansion(input, [], drop, message)
      assert_dropped_in_expansion(%{"@graph" => [input]}, [], drop, message)

      assert_dropped_in_expansion(
        %{"@included" => [input]},
        [%{"@included" => []}],
        drop,
        message
      )
    end

    test "an object with only @language" do
      assert_dropped_in_expansion(
        %{"http://example.com/p" => %{"@language" => "en"}},
        [],
        {:object_with_only_language, %{value: %{"@language" => "en"}}},
        ~s(Object with only @language is dropped: %{"@language" => "en"})
      )
    end

    test "a value object without a value, but with other entries" do
      assert_dropped_in_expansion(
        %{"http://example.com/p" => %{"@value" => nil, "@language" => "en"}},
        [],
        {:null_value, %{value: %{"@value" => nil, "@language" => "en"}}},
        ~s(Value object without a value is dropped: %{"@language" => "en", "@value" => nil})
      )

      assert_dropped_in_expansion(
        %{"http://example.com/p" => %{"@value" => nil, "@type" => "http://example.com/t"}},
        [],
        {:null_value, %{value: %{"@value" => nil, "@type" => "http://example.com/t"}}},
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
        {:map_key_without_value, %{key: "de", property: "label"}},
        ~s(Key "de" of the map "label" has no value and is dropped)
      )

      assert_dropped_in_expansion(
        %{"@context" => context, "indexed" => %{"a" => "value", "b" => []}},
        [%{"http://example.com/indexed" => [%{"@value" => "value", "@index" => "a"}]}],
        {:map_key_without_value, %{key: "b", property: "indexed"}},
        ~s(Key "b" of the map "indexed" has no value and is dropped)
      )
    end

    test "the value of a keyword that is not processed in a node object" do
      assert_dropped_in_expansion(
        %{"@context" => %{"summary" => "@vocab"}, "summary" => "added"},
        [%{"@vocab" => nil}],
        {:unprocessed_keyword, %{keyword: "@vocab", value: "added"}},
        ~s(Keyword @vocab is not processed here and its value is dropped: "added")
      )

      assert_dropped_in_expansion(
        %{"@id" => "http://example.com/s", "@default" => "added"},
        [%{"@id" => "http://example.com/s", "@default" => nil}],
        {:unprocessed_keyword, %{keyword: "@default", value: "added"}},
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
        assert handled(&JSON.LD.expand(input, safe: &1)) == {JSON.LD.expand(input), []}
      end

      assert JSON.LD.expand(%{"http://example.com/p" => []}, safe: true) ==
               [%{"http://example.com/p" => []}]
    end
  end

  describe "conversion to RDF" do
    @node_without_statement {:node_without_statement, %{subject: "http://example.com/s"}}

    test "a graph name that is not a valid IRI" do
      # The node with the name of the graph is dropped too. It lies in a graph that is
      # processed after the misnamed one, so that the graph name is reported first. Its
      # own graph is left empty, and with it the node that names this graph.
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
        [
          {:relative_graph_reference, %{graph: "http://example.com/a b"}},
          {:relative_subject_reference, %{subject: "http://example.com/a b"}},
          {:node_without_statement, %{subject: "http://example.com/z"}}
        ],
        ~s(Graph "http://example.com/a b" is not a valid IRI and is dropped)
      )
    end

    test "a node whose identifier is not a valid IRI" do
      %{"@id" => "http://example.com/a b", "http://example.com/p" => "o"}
      |> assert_dropped(
        Dataset.new(),
        {:relative_subject_reference, %{subject: "http://example.com/a b"}},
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
        {:relative_type_reference,
         %{subject: "http://example.com/s", types: ["http://example.com/a b"]}},
        ~s(A type of "http://example.com/s" is not a valid IRI and is dropped)
      )
    end

    # In the following tests the dropped data is all the node has, so that the node is
    # left without a statement, which is a drop of its own.

    test "a property that is not a valid IRI" do
      %{"@id" => "http://example.com/s", "http://example.com/a b" => "o"}
      |> assert_dropped(
        Dataset.new(),
        [
          {:relative_predicate_reference, %{property: "http://example.com/a b"}},
          @node_without_statement
        ],
        ~s(Property "http://example.com/a b" is not a valid IRI and is dropped)
      )
    end

    test "a node reference that is not a valid IRI" do
      value = %{"@id" => "http://example.com/z z"}

      # The node map has an entry for the node that is referred to, which is dropped too.
      %{"@id" => "http://example.com/s", "http://example.com/p" => value}
      |> assert_dropped(
        Dataset.new(),
        [
          {:relative_object_reference,
           %{subject: "http://example.com/s", property: "http://example.com/p", value: value}},
          {:relative_subject_reference, %{subject: "http://example.com/z z"}},
          @node_without_statement
        ],
        ~s(A value of "http://example.com/p" on "http://example.com/s" is not valid and is dropped)
      )
    end

    test "a value with a language tag that is not well-formed" do
      value = %{"@value" => "o", "@language" => "not a language tag"}

      %{"@id" => "http://example.com/s", "http://example.com/p" => value}
      |> assert_dropped(
        Dataset.new(),
        [
          {:invalid_language_value,
           %{subject: "http://example.com/s", property: "http://example.com/p", value: value}},
          @node_without_statement
        ],
        ~s(A value of "http://example.com/p" on "http://example.com/s" is not valid and is dropped)
      )
    end

    test "a list item with a language tag that is not well-formed" do
      item = %{"@value" => "o", "@language" => "not a language tag"}

      %{"@id" => "http://example.com/s", "http://example.com/p" => %{"@list" => ["first", item]}}
      |> assert_dropped(
        Dataset.new([
          {~I<http://example.com/s>, ~I<http://example.com/p>, ~B<b0>},
          {~B<b0>, RDF.first(), "first"},
          {~B<b0>, RDF.rest(), ~B<b1>},
          {~B<b1>, RDF.rest(), RDF.nil()}
        ]),
        {:invalid_language_value, %{value: item}},
        ~s(A list item is not valid and is dropped: %{"@language" => "not a language tag", "@value" => "o"})
      )
    end

    test "a list item that refers to a node whose identifier is not a valid IRI" do
      item = %{"@id" => "http://example.com/z z"}

      %{"@id" => "http://example.com/s", "http://example.com/p" => %{"@list" => [item]}}
      |> assert_dropped(
        Dataset.new([
          {~I<http://example.com/s>, ~I<http://example.com/p>, ~B<b0>},
          {~B<b0>, RDF.rest(), RDF.nil()}
        ]),
        [
          {:relative_object_reference, %{value: item}},
          {:relative_subject_reference, %{subject: "http://example.com/z z"}}
        ],
        ~s(A list item is not valid and is dropped: %{"@id" => "http://example.com/z z"})
      )
    end

    test "a base direction when the :rdf_direction option is not set" do
      value = %{"@value" => "o", "@language" => "ar", "@direction" => "rtl"}
      input = %{"@id" => "http://example.com/s", "http://example.com/p" => value}

      assert_dropped(
        input,
        Dataset.new({~I<http://example.com/s>, ~I<http://example.com/p>, ~L"o"ar}),
        {:rdf_direction_not_set, %{value: value}},
        "The base direction of a value is dropped, as the :rdf_direction option is not set: " <>
          ~s(%{"@direction" => "rtl", "@language" => "ar", "@value" => "o"})
      )

      expected =
        Dataset.new(
          {~I<http://example.com/s>, ~I<http://example.com/p>,
           RDF.literal("o", datatype: "https://www.w3.org/ns/i18n#ar_rtl")}
        )

      assert JSON.LD.to_rdf(input, rdf_direction: "i18n-datatype", safe: true) == expected

      assert handled(&JSON.LD.to_rdf(input, rdf_direction: "i18n-datatype", safe: &1)) ==
               {expected, []}
    end

    test "a blank node as property" do
      input = %{"@id" => "http://example.com/s", "_:p" => "o"}
      # the identifier of the document, not the one it is relabelled to
      drops = [
        {:blank_node_predicate, %{property: "_:p", path: ["_:p"]}},
        @node_without_statement
      ]

      message = ~s(Property "_:p" is a blank node and is dropped)

      assert_dropped(input, Dataset.new(), drops, message, produce_generalized_rdf: false)

      # generalized RDF is not supported, so that the property is dropped in any case
      assert_dropped(input, Dataset.new(), drops, message)
    end

    test "a node that is not part of any statement" do
      for entry <- [%{"@type" => []}, %{"http://example.com/p" => []}, %{"@graph" => []}] do
        %{"@id" => "http://example.com/s"}
        |> Map.merge(entry)
        |> assert_dropped(
          Dataset.new(),
          @node_without_statement,
          ~s(Node "http://example.com/s" is not part of any statement and is dropped)
        )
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
        {:node_without_statement, %{subject: "http://example.com/added"}},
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
      assert handled(&JSON.LD.to_rdf(input, safe: &1)) == {JSON.LD.to_rdf(input), []}
      assert JSON.LD.to_rdf(input) |> Dataset.statement_count() == 4
    end
  end

  describe "reader functions" do
    @invalid_property_error %JSON.LD.Error{
      code: "safe mode",
      message: ~s(Property "summary" does not expand to an IRI and is dropped, with its value)
    }

    test "return the error" do
      input = Jason.encode!(Map.put(@signed, "summary", "added"))

      assert JSON.LD.read_string(input) == {:ok, @signed_dataset}
      assert JSON.LD.read_string(input, safe: true) == {:error, @invalid_property_error}
    end

    test "return the error a handler raises with JSON.LD.SafeMode.fail/2" do
      input = Jason.encode!(Map.put(@signed, "summary", "added"))

      assert JSON.LD.read_string(input, safe: &JSON.LD.SafeMode.fail/2) ==
               {:error, @invalid_property_error}
    end

    test "return the error for a document consisting of a scalar" do
      assert JSON.LD.read_string(~s("added")) == {:ok, Dataset.new()}

      assert JSON.LD.read_string(~s("added"), safe: true) ==
               {:error,
                %JSON.LD.Error{
                  code: "safe mode",
                  message: ~s(Free-floating scalar "added" is dropped)
                }}
    end

    test "raise the error in their bang variant" do
      input = Jason.encode!(Map.put(@signed, "summary", "added"))

      assert_raise_json_ld_error "safe mode", fn -> JSON.LD.read_string!(input, safe: true) end
    end
  end
end
