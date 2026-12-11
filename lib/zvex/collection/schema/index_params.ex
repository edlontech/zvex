defmodule Zvex.Collection.Schema.IndexParams do
  @moduledoc """
  Index configuration for a schema field.

  Used by `Zvex.Collection.Schema.add_field/4` when the `:index` option is
  provided, and by `Zvex.Collection.create_index/3` for runtime index creation.

  ## Fields

  | Field | Applies to | Description |
  |---|---|---|
  | `:type` | all | **Required.** Index algorithm: `:hnsw`, `:ivf`, `:flat`, `:ivf_rabitq`, `:vamana`, `:diskann`, `:invert`, or `:fts`. |
  | `:metric` | vector | Distance metric: `:l2`, `:ip`, `:cosine`, or `:mipsl2`. |
  | `:quantize` | vector | Quantization: `:fp16`, `:int8`, `:int4`, `:pq` (IVF only), or `:rabitq` (IVF_RABITQ only). An `:ivf_rabitq` index accepts only `:rabitq`, which it uses by default. |
  | `:enable_rotate` | vector | Rotate vectors before quantization: random rotation for `:int8`/`:int4`, learned OPQ with `:pq`. zvec ignores it on IVF_RABITQ. |
  | `:pq` | IVF | Keyword list of PQ settings; requires `quantize: :pq` on an `:ivf` index: `:num_chunk` (default 8), `:num_bits` (4 or 8, default 8), `:fast_scan` (requires `num_bits: 4`, default `false`), `:opq_iter` (default 5), `:opq_pq_iter` (default 4). |
  | `:m` | HNSW | Max connections per node (higher = better recall, more memory). |
  | `:ef_construction` | HNSW | Build-time search width (higher = better index, slower build). |
  | `:n_list` | IVF, IVF_RABITQ | Number of inverted-file partitions (IVF_RABITQ default 1024). |
  | `:n_iters` | IVF | K-means training iterations. |
  | `:use_soar` | IVF | Enable SOAR (spilling with orthogonality-amplified residuals). |
  | `:total_bits` | IVF_RABITQ | RaBitQ bits per dimension, 1 to 9 (default 7; 0 also selects 7). |
  | `:sample_count` | IVF_RABITQ | Vectors sampled for training (default 0 = all). |
  | `:max_degree` | Vamana, DiskANN | Maximum out-degree of each graph node (Vamana default 64, DiskANN default 100). |
  | `:search_list_size` | Vamana | Candidate list size during construction (default 100). |
  | `:alpha` | Vamana | RobustPrune alpha factor, a float (default 1.2). |
  | `:saturate_graph` | Vamana | Force every node to reach `:max_degree` (default `false`). |
  | `:use_contiguous_memory` | Vamana | Allocate one contiguous memory arena (default `false`). |
  | `:two_pass_build` | Vamana | Run the second full-graph construction pass (default `true`). |
  | `:list_size` | DiskANN | Candidate list size during construction (default 50). |
  | `:pq_chunk_num` | DiskANN | PQ chunk count (default 0 = automatic). |
  | `:enable_range_opt` | invert | Enable range query optimization. |
  | `:enable_wildcard` | invert | Enable wildcard/prefix matching. |
  | `:tokenizer` | fts | Tokenizer: `:standard` (zvec default), `:ngram`, `:whitespace`, or `:jieba`. |
  | `:filters` | fts | Token filters applied in order: `:lowercase`, `:ascii_folding`, `:stemmer`, `:code`. |
  | `:extra_params` | fts | Map of tokenizer and filter settings, sent to zvec as JSON (for example `%{stemmer_lang: "english"}`). |

  Omitted vector options take zvec's defaults, which `Zvex.Collection.schema/1`
  reads back. `:enable_range_opt` and `:enable_wildcard` default to `false`. An
  option of the wrong type (for example `m: "32"`), an unknown `:metric` or
  `:quantize`, or an unknown `:pq` key returns `Zvex.Error.Invalid.Argument`.

  An `:ivf_rabitq` index requires a `:vector_fp32` field with a dimension of
  64 to 4095 and an `:l2`, `:ip` or `:cosine` metric; zvec rejects anything
  else when the collection or index is created.

  `quantize: :pq` requires an `:ivf` index on a `:vector_fp32` field with an
  `:l2`, `:ip` or `:cosine` metric, and `:pq` without `quantize: :pq` is
  rejected. With `num_bits: 4` the dimension must be divisible by
  `:num_chunk`.

  IVF_RABITQ needs arm64, or x86_64 with AVX2 or AVX512, on Linux or macOS.
  DiskANN needs x86_64 or arm64 on Linux, macOS or Windows. Only macOS arm64
  is verified.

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
    :enable_rotate,
    :pq,
    :m,
    :ef_construction,
    :n_list,
    :n_iters,
    :use_soar,
    :total_bits,
    :sample_count,
    :max_degree,
    :search_list_size,
    :alpha,
    :saturate_graph,
    :use_contiguous_memory,
    :two_pass_build,
    :list_size,
    :pq_chunk_num,
    :enable_range_opt,
    :enable_wildcard,
    :tokenizer,
    :filters,
    :extra_params
  ]

  @typedoc "Index configuration struct. See module documentation for field details."
  @type t :: %__MODULE__{
          type: :hnsw | :ivf | :flat | :ivf_rabitq | :vamana | :diskann | :invert | :fts,
          metric: :l2 | :ip | :cosine | :mipsl2 | nil,
          quantize: :fp16 | :int8 | :int4 | :pq | :rabitq | nil,
          enable_rotate: boolean() | nil,
          pq: keyword() | nil,
          m: pos_integer() | nil,
          ef_construction: pos_integer() | nil,
          n_list: pos_integer() | nil,
          n_iters: pos_integer() | nil,
          use_soar: boolean() | nil,
          total_bits: non_neg_integer() | nil,
          sample_count: non_neg_integer() | nil,
          max_degree: pos_integer() | nil,
          search_list_size: pos_integer() | nil,
          alpha: number() | nil,
          saturate_graph: boolean() | nil,
          use_contiguous_memory: boolean() | nil,
          two_pass_build: boolean() | nil,
          list_size: pos_integer() | nil,
          pq_chunk_num: non_neg_integer() | nil,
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
      enable_rotate: Keyword.get(opts, :enable_rotate),
      pq: Keyword.get(opts, :pq),
      m: Keyword.get(opts, :m),
      ef_construction: Keyword.get(opts, :ef_construction),
      n_list: Keyword.get(opts, :n_list),
      n_iters: Keyword.get(opts, :n_iters),
      use_soar: Keyword.get(opts, :use_soar),
      total_bits: Keyword.get(opts, :total_bits),
      sample_count: Keyword.get(opts, :sample_count),
      max_degree: Keyword.get(opts, :max_degree),
      search_list_size: Keyword.get(opts, :search_list_size),
      alpha: Keyword.get(opts, :alpha),
      saturate_graph: Keyword.get(opts, :saturate_graph),
      use_contiguous_memory: Keyword.get(opts, :use_contiguous_memory),
      two_pass_build: Keyword.get(opts, :two_pass_build),
      list_size: Keyword.get(opts, :list_size),
      pq_chunk_num: Keyword.get(opts, :pq_chunk_num),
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
        {:pq, kw} when is_list(kw) -> {:pq, if(Keyword.keyword?(kw), do: Map.new(kw), else: kw)}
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
