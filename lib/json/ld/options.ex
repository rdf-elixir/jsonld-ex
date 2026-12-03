defmodule JSON.LD.Options do
  @moduledoc """
  Options accepted by the JSON-LD processing algorithms.

  as specified at <https://www.w3.org/TR/json-ld11-api/#the-jsonldoptions-type>

  ## Additional options

  Besides the standard JSON-LD options described in the specification, this implementation
  provides the following additional options:

  - `:lowercase_language` - When set to `true` (default), language tags are automatically
    converted to lowercase during processing.
  - `:warn` - Configures how warnings are handled during processing. Possible values:
    - `:default` - Uses the value from the application config (defaults to `:log`)
    - `:ignore` - Silently ignores warnings
    - `:raise` - Raises an exception on warnings
    - `:log` - Logs warnings using Logger
    - `true` - Same as `:default`
    - `false` - Same as `:ignore`
    - A function accepting a message string

    The default warning behavior can be configured in your application config:

        config :json_ld,
          warn: :log  # or any other valid warning option, except :default

  - `:safe` - When set to `true`, processing fails with a `JSON.LD.Error` with code
    `safe mode` wherever the algorithms would otherwise drop data of the input without an
    error (default: `false`). A function is called in these places instead and decides
    itself. See the section on safe mode below.

  ## Safe mode

  The JSON-LD algorithms drop what they cannot interpret: a property the context does not
  define, a node whose identifier is not a valid IRI, a value with a language tag that is
  not well-formed. The RDF of such a document does not stand for all of the document.
  This matters wherever the RDF is taken for the document, above all when a digital
  signature is computed over the canonical form of the RDF: what is added to a signed
  document in such a place leaves its signature valid.

  With `safe: true` processing fails in these places instead. The option is modelled on
  the safe mode of jsonld.js, but the checks are not identical.

  The expansion, and with it every function that expands its input, fails on

  - a property that does not expand to an IRI or a keyword
  - a free-floating value at the top level, in `@graph` or in `@included`: a scalar, a
    value object, a list or a node object with nothing but an `@id`
  - a value object without a value but with other entries, and an object with nothing
    but `@language`
  - a key of a language, index, id or type map that has no value
  - the value of a keyword that is not processed in a node object

  The conversion to RDF fails in addition on

  - a node identifier, type, property or graph name that is not a valid IRI, which
    includes a blank node as property
  - a value that is not valid, like one with a language tag that is not well-formed, also
    as an item of a list
  - a base direction, when `:rdf_direction` is not set
  - a node identifier that is not part of any statement

  The following are dropped in safe mode too:

  - `null` values, empty arrays and empty objects
  - `@index` values, such as the keys of an index map
  - the order of the values of a property and duplicates among them, unless it is a list
  - the digits of a number beyond the precision of a double

  Give the option to the function that receives the original document. In
  `doc |> JSON.LD.expand() |> JSON.LD.to_rdf(safe: true)` the expansion has dropped its
  share already, when the conversion to RDF checks the rest. The paths a handler gets lead
  into what the function received, too.

  Safe mode asserts that the RDF stands for all of the document, not that the document
  says what the RDF says. The context is part of the input: one that swaps the definitions
  of two terms turns a document into a different one with the same RDF. An application
  that verifies a signature over the RDF should go on with the RDF, or with what
  `JSON.LD.from_rdf/2` and a compaction with a context of its own make of it, and not
  with the document as it was received.

  ### Handlers

  With a function as the value of the option, processing does not fail in these places.
  The function is called with what is dropped and decides itself whether processing goes
  on. See `JSON.LD.SafeMode` for the handlers and the codes they are called with.

  ## Limitations

  The `:produce_generalized_rdf` option is currently not supported due to lack of Generalized RDF
  support in RDF.ex.
  """

  alias RDF.IRI

  @type warn_method :: :default | :ignore | :raise | :log | boolean | (binary -> any)

  @type t :: %__MODULE__{
          # The base IRI to use when expanding or compacting the document. If set, this overrides the input document's IRI.
          base: String.t() | nil,
          # If set to true, the JSON-LD processor replaces arrays with just one element with that element during compaction.
          compact_arrays: boolean,
          # Determines if IRIs are compacted relative to the base option or document location when compacting.
          compact_to_relative: boolean,
          # The callback of the loader to be used to retrieve remote documents and contexts, implementing the LoadDocumentCallback.
          # If specified, it is used to retrieve remote documents and contexts;
          # otherwise, if not specified, the processor's built-in loader is used.
          document_loader: nil,
          # A context that is used to initialize the active context when expanding a document.
          expand_context: map | String.t() | nil,
          # If set to true, when extracting JSON-LD script elements from HTML, unless a specific fragment identifier is targeted, extracts all encountered JSON-LD script elements using an array form, if necessary.
          extract_all_scripts: boolean,
          # When the resulting contentType is text/html or application/xhtml+xml, this option determines the profile to use for selecting JSON-LD script elements.
          profile: String.t() | nil,
          # One or more IRIs to use in the request as a profile parameter.
          request_profile: String.t() | list(String.t()) | nil,
          # Enables
          # - special frame processing rules for the Expansion Algorithm.
          # - special rules for the Serialize RDF as JSON-LD Algorithm to use JSON-LD native types as values, where possible.
          frame_expansion: boolean,
          # If set to true, certain algorithm processing steps where indicated are ordered lexicographically. If false, order is not considered in processing.
          ordered: boolean,
          # Enables special rules for the Serialize RDF as JSON-LD Algorithm causing rdf:type properties to be kept as IRIs in the output, rather than use @type.
          use_rdf_type: boolean,
          # Causes the Serialize RDF as JSON-LD Algorithm to use native JSON values in value objects avoiding the need for an explicitly @type.
          use_native_types: boolean,
          # Determines how value objects containing a base direction are transformed to and from RDF.
          rdf_direction: String.t() | nil,
          # If set to true, the JSON-LD processor may emit blank nodes for triple predicates, otherwise they will be omitted.
          # Note: The use of blank node identifiers to label properties is obsolete, and may be removed in a future version of JSON-LD, as is the support for generalized RDF Datasets and thus the produceGeneralizedRdf option may be also be removed.
          produce_generalized_rdf: boolean,
          processing_mode: String.t(),
          lowercase_language: boolean,
          warn: warn_method(),
          safe: boolean | JSON.LD.SafeMode.handler()
        }

  @type convertible :: t | keyword | Enum.t()

  defstruct base: nil,
            compact_arrays: true,
            compact_to_relative: true,
            document_loader: nil,
            expand_context: nil,
            extract_all_scripts: false,
            profile: nil,
            request_profile: nil,
            frame_expansion: false,
            ordered: false,
            use_rdf_type: false,
            use_native_types: false,
            rdf_direction: nil,
            produce_generalized_rdf: true,
            processing_mode: "json-ld-1.1",
            lowercase_language: true,
            warn: :default,
            safe: false

  def warn_default, do: Application.get_env(:json_ld, :warn, :log)

  @spec new :: t
  def new, do: %__MODULE__{}

  @spec new(convertible) :: t
  def new(%__MODULE__{} = options), do: validate!(options)

  def new(options) do
    struct(__MODULE__, options)
    |> set_base(options[:base])
    |> validate!()
  end

  def extract(%__MODULE__{} = options), do: {validate!(options), []}

  def extract(options) when is_list(options) do
    processor_options = new(options)
    other_options = Keyword.drop(options, Map.keys(processor_options))
    {processor_options, other_options}
  end

  # Any other value would otherwise switch safe mode off without a word.
  defp validate!(%__MODULE__{safe: safe} = options)
       when is_boolean(safe) or is_function(safe, 2),
       do: options

  defp validate!(%__MODULE__{safe: safe}) do
    raise ArgumentError,
          "Invalid value for the :safe option, expected a boolean or a function of arity 2: #{inspect(safe)}"
  end

  @spec set_base(t, IRI.coercible()) :: t
  def set_base(%__MODULE__{} = options, base) do
    %__MODULE__{options | base: base && base |> IRI.coerce_base() |> to_string()}
  end
end
