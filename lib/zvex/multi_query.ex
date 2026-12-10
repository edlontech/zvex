defmodule Zvex.MultiQuery do
  @moduledoc """
  Fluent builder for multi-vector and hybrid (vector + full-text) search with reranking.

  A multi-query runs two or more `Zvex.MultiQuery.SubQuery` searches, each
  against its own vector field with a dense or sparse query vector, and fuses
  their hit lists into one ranked list of at most `top_k` documents.

  ## Example

      alias Zvex.MultiQuery
      alias Zvex.MultiQuery.SubQuery

      dense =
        SubQuery.new("dense", Zvex.Vector.from_list([0.1, 0.2, 0.3, 0.4], :fp32))
        |> SubQuery.num_candidates(50)
        |> SubQuery.hnsw(ef: 100)

      sparse = SubQuery.new("sparse", Zvex.Vector.from_sparse([3, 17], [0.8, 0.4], :sparse_fp32))

      MultiQuery.new()
      |> MultiQuery.add(dense)
      |> MultiQuery.add(sparse)
      |> MultiQuery.weighted([0.7, 0.3])
      |> MultiQuery.top_k(10)
      |> MultiQuery.execute(collection)
      # {:ok, [%Zvex.Query.Result{pk: "doc-1", score: 0.91, doc_id: 0, fields: %{...}}]}

  ## Behavior

  - At least two sub-queries are required; zvec rejects fewer.
  - Sub-queries may search vectors or `:fts` text (see
    `Zvex.MultiQuery.SubQuery.match/2`). zvec normalizes BM25 text scores
    to `[0, 1)` before weighted rerank.
  - Rerank defaults to RRF with `rank_constant: 60`. `rrf/2` sets the
    constant, `weighted/2` sets one weight per sub-query, in `add/2` order.
  - Scores are fused scores: higher is better, and results come back
    highest first. This is the opposite of L2 distances from `Zvex.Query`.
  - Each sub-query contributes at most its `num_candidates` hits, so a
    `num_candidates` below `top_k` can return fewer than `top_k` results.
  - `output_fields` `[]` (the default) returns all scalar fields.
  - `doc_id` in results is always `0`: the zvec C API cannot request it for
    multi-queries.
  """

  alias Zvex.MultiQuery.SubQuery

  defstruct sub_queries: [],
            top_k: 10,
            filter: nil,
            output_fields: [],
            include_vector: false,
            rerank: nil

  @typedoc "Rerank strategy. `nil` uses zvec's default, RRF with rank constant 60."
  @type rerank :: nil | {:rrf, pos_integer()} | {:weighted, [float()]}

  @typedoc "A multi-vector query built with the fluent API."
  @type t :: %__MODULE__{
          sub_queries: [SubQuery.t()],
          top_k: pos_integer(),
          filter: String.t() | nil,
          output_fields: [String.t()],
          include_vector: boolean(),
          rerank: rerank()
        }

  @doc "Creates a multi-query with default values (`top_k: 10`, RRF rerank, no sub-queries)."
  @spec new() :: t()
  def new, do: %__MODULE__{}

  @doc "Appends a sub-query. Order matters for `weighted/2`."
  @spec add(t(), SubQuery.t()) :: t()
  def add(%__MODULE__{} = mq, %SubQuery{} = sub) do
    %{mq | sub_queries: mq.sub_queries ++ [sub]}
  end

  @doc "Sets the maximum number of fused results to return (default `10`)."
  @spec top_k(t(), pos_integer()) :: t()
  def top_k(%__MODULE__{} = mq, k) when is_integer(k) and k > 0, do: %{mq | top_k: k}

  @doc "Applies a zvec filter expression to every sub-query (e.g. `\"category = 'books'\"`)."
  @spec filter(t(), String.t()) :: t()
  def filter(%__MODULE__{} = mq, expr) when is_binary(expr), do: %{mq | filter: expr}

  @doc "Restricts which scalar fields are returned. `[]` (default) returns all."
  @spec output_fields(t(), [String.t()]) :: t()
  def output_fields(%__MODULE__{} = mq, fields) when is_list(fields),
    do: %{mq | output_fields: fields}

  @doc "When `true`, includes vector data in each result (default `false`)."
  @spec include_vector(t(), boolean()) :: t()
  def include_vector(%__MODULE__{} = mq, bool) when is_boolean(bool),
    do: %{mq | include_vector: bool}

  @doc """
  Fuses results with Reciprocal Rank Fusion: each hit scores
  `1 / (rank_constant + rank + 1)`, summed across sub-queries.

  ## Options

  - `:rank_constant` (default `60`).
  """
  @spec rrf(t(), keyword()) :: t()
  def rrf(%__MODULE__{} = mq, opts \\ []) do
    k = Keyword.get(opts, :rank_constant, 60)

    unless is_integer(k) and k > 0 do
      raise ArgumentError, "rank_constant must be a positive integer, got: #{inspect(k)}"
    end

    %{mq | rerank: {:rrf, k}}
  end

  @doc """
  Fuses results by weighted score: each hit's score is normalized for its
  field's metric and multiplied by its sub-query's weight. Give exactly one
  weight per sub-query, in `add/2` order.
  """
  @spec weighted(t(), [number()]) :: t()
  def weighted(%__MODULE__{} = mq, weights) when is_list(weights) do
    unless Enum.all?(weights, &is_number/1) do
      raise ArgumentError, "weights must be numbers, got: #{inspect(weights)}"
    end

    %{mq | rerank: {:weighted, Enum.map(weights, &(&1 * 1.0))}}
  end

  @doc """
  Executes the multi-query against the given collection.

  Returns `Zvex.Query.Result` structs sorted by fused score, highest first.
  zvec validates the query: fewer than two sub-queries, an unknown field, a
  vector of the wrong kind for its field, or a weight count different from
  the sub-query count return `{:error, Zvex.Error.t()}`. On a collection with
  no data zvec skips reranking, so a weight count mismatch returns `{:ok, []}`.
  """
  @spec execute(t(), Zvex.Collection.t()) ::
          {:ok, [Zvex.Query.Result.t()]} | {:error, Zvex.Error.t()}
  def execute(%__MODULE__{} = mq, %Zvex.Collection{} = collection) do
    case Zvex.Native.collection_multi_query(collection.ref, to_native_map(mq)) do
      {:ok, results} -> {:ok, Enum.map(results, &Zvex.Query.Result.from_native/1)}
      {:error, _} = err -> Zvex.Error.from_native(err)
    end
  end

  @doc "Like `execute/2` but raises on error."
  @spec execute!(t(), Zvex.Collection.t()) :: [Zvex.Query.Result.t()]
  def execute!(mq, collection) do
    execute(mq, collection) |> Zvex.Error.unwrap!()
  end

  @doc false
  @spec to_native_map(t()) :: map()
  def to_native_map(%__MODULE__{} = mq) do
    %{
      sub_queries: Enum.map(mq.sub_queries, &sub_query_to_native/1),
      top_k: mq.top_k,
      filter: mq.filter,
      output_fields: mq.output_fields,
      include_vector: mq.include_vector,
      rerank: mq.rerank
    }
  end

  defp sub_query_to_native(%SubQuery{} = sub) do
    native = %{
      field: sub.field,
      vector: sub.vector,
      num_candidates: sub.num_candidates,
      params: convert_params(sub.params)
    }

    if sub.fts, do: Map.put(native, :fts, sub.fts), else: native
  end

  defp convert_params(nil), do: nil
  defp convert_params({type, opts}), do: {type, Map.new(opts)}
end

defimpl Inspect, for: Zvex.MultiQuery do
  import Inspect.Algebra

  def inspect(%Zvex.MultiQuery{} = mq, opts) do
    body =
      [
        concat(["sub_queries: ", to_doc(length(mq.sub_queries), opts)]),
        concat(["top_k: ", to_doc(mq.top_k, opts)]),
        concat(["rerank: ", to_doc(mq.rerank || {:rrf, 60}, opts)]),
        if(mq.filter, do: concat(["filter: ", to_doc(mq.filter, opts)])),
        if(mq.output_fields != [],
          do: concat(["output_fields: ", to_doc(mq.output_fields, opts)])
        ),
        if(mq.include_vector, do: "include_vector: true")
      ]
      |> Enum.reject(&is_nil/1)
      |> Enum.intersperse(", ")
      |> concat()

    concat(["#Zvex.MultiQuery<", body, ">"])
  end
end
