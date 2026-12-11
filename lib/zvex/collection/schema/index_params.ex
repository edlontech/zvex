defmodule Zvex.Collection.Schema.IndexParams do
  @moduledoc """
  Index configuration for a schema field.

  Used by `Zvex.Collection.Schema.add_field/4` when the `:index` option is
  provided, and by `Zvex.Collection.create_index/3` for runtime index creation.

  ## Fields

  | Field | Applies to | Description |
  |---|---|---|
  | `:type` | all | **Required.** Index algorithm: `:hnsw`, `:ivf`, `:flat`, `:invert`, or `:fts`. |
  | `:metric` | vector | Distance metric: `:l2`, `:ip`, `:cosine`, or `:mipsl2`. |
  | `:quantize` | vector | Quantization: `:fp16`, `:int8`, or `:int4`. |
  | `:m` | HNSW | Max connections per node (higher = better recall, more memory). |
  | `:ef_construction` | HNSW | Build-time search width (higher = better index, slower build). |
  | `:n_list` | IVF | Number of inverted-file partitions. |
  | `:n_iters` | IVF | K-means training iterations. |
  | `:use_soar` | IVF | Enable SOAR (spilling with orthogonality-amplified residuals). |
  | `:enable_range_opt` | invert | Enable range query optimization. |
  | `:enable_wildcard` | invert | Enable wildcard/prefix matching. |
  | `:tokenizer` | fts | Tokenizer: `:standard` (zvec default), `:ngram`, `:whitespace`, or `:jieba`. |
  | `:filters` | fts | Token filters applied in order: `:lowercase`, `:ascii_folding`, `:stemmer`, `:code`. |
  | `:extra_params` | fts | Map of tokenizer and filter settings, sent to zvec as JSON (for example `%{stemmer_lang: "english"}`). |

  Omitted vector options (`:m`, `:ef_construction`, `:n_list`, `:n_iters`,
  `:use_soar`) take zvec's defaults, which `Zvex.Collection.schema/1` reads
  back. `:enable_range_opt` and `:enable_wildcard` default to `false`. An
  option of the wrong type (for example `m: "32"`), or an unknown `:metric` or
  `:quantize`, returns `Zvex.Error.Invalid.Argument`.

  An `:fts` index is only valid on `:string` fields. Omitting `:filters` keeps
  zvec's default `[:lowercase]`, while `filters: []` applies no filters at all.
  zvec validates the tokenizer, filters and extra params; an unknown name
  returns `Zvex.Error.Invalid.Argument` when the index is created.
  `Zvex.Collection.schema/1` returns `:extra_params` with string keys, as
  decoded from JSON.
  """

  defstruct [
    :type,
    :metric,
    :quantize,
    :m,
    :ef_construction,
    :n_list,
    :n_iters,
    :use_soar,
    :enable_range_opt,
    :enable_wildcard,
    :tokenizer,
    :filters,
    :extra_params
  ]

  @typedoc "Index configuration struct. See module documentation for field details."
  @type t :: %__MODULE__{
          type: :hnsw | :ivf | :flat | :invert | :fts,
          metric: :l2 | :ip | :cosine | :mipsl2 | nil,
          quantize: :fp16 | :int8 | :int4 | nil,
          m: pos_integer() | nil,
          ef_construction: pos_integer() | nil,
          n_list: pos_integer() | nil,
          n_iters: pos_integer() | nil,
          use_soar: boolean() | nil,
          enable_range_opt: boolean() | nil,
          enable_wildcard: boolean() | nil,
          tokenizer: atom() | nil,
          filters: [atom()] | nil,
          extra_params: map() | nil
        }

  @doc """
  Builds an `IndexParams` struct from a keyword list.

  The `:type` key is required; all others are optional and default to `nil`
  (which lets zvec use its own defaults).
  """
  @spec from_opts(keyword()) :: t()
  def from_opts(opts) when is_list(opts) do
    %__MODULE__{
      type: Keyword.fetch!(opts, :type),
      metric: Keyword.get(opts, :metric),
      quantize: Keyword.get(opts, :quantize),
      m: Keyword.get(opts, :m),
      ef_construction: Keyword.get(opts, :ef_construction),
      n_list: Keyword.get(opts, :n_list),
      n_iters: Keyword.get(opts, :n_iters),
      use_soar: Keyword.get(opts, :use_soar),
      enable_range_opt: Keyword.get(opts, :enable_range_opt),
      enable_wildcard: Keyword.get(opts, :enable_wildcard),
      tokenizer: Keyword.get(opts, :tokenizer),
      filters: Keyword.get(opts, :filters),
      extra_params: Keyword.get(opts, :extra_params)
    }
  end

  @doc false
  @spec to_native(map()) :: map()
  def to_native(map) when is_map(map) do
    for {key, value} <- map, value != nil, into: %{} do
      case {key, value} do
        {:tokenizer, t} -> {:tokenizer, to_string(t)}
        {:filters, fs} when is_list(fs) -> {:filters, Enum.map(fs, &to_string/1)}
        {:extra_params, p} when is_map(p) -> {:extra_params, JSON.encode!(p)}
        pair -> pair
      end
    end
  end
end

defimpl Inspect, for: Zvex.Collection.Schema.IndexParams do
  import Inspect.Algebra

  def inspect(%Zvex.Collection.Schema.IndexParams{} = p, opts) do
    body =
      p
      |> Map.from_struct()
      |> Enum.reject(fn {_, v} -> is_nil(v) end)
      |> Enum.map(fn {k, v} -> concat([to_string(k), ": ", to_doc(v, opts)]) end)
      |> Enum.intersperse(", ")
      |> concat()

    concat(["#Zvex.Collection.Schema.IndexParams<", body, ">"])
  end
end
