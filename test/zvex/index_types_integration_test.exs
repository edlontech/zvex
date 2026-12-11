defmodule Zvex.IndexTypesIntegrationTest do
  use ExUnit.Case, async: false

  import Zvex.TestDir

  alias Zvex.Collection
  alias Zvex.Collection.Schema
  alias Zvex.Document
  alias Zvex.Query
  alias Zvex.Vector

  setup_all do
    Zvex.initialize()
    on_exit(fn -> if Zvex.initialized?(), do: Zvex.shutdown() end)
    :ok
  end

  setup :create_test_dir

  @dimension 64
  @doc_count 200
  @top_k 10

  @options [
    ivf_rabitq: [n_list: 4, total_bits: 4, sample_count: 128],
    vamana: [
      max_degree: 32,
      search_list_size: 64,
      alpha: 1.5,
      saturate_graph: true,
      use_contiguous_memory: true,
      two_pass_build: false
    ],
    diskann: [max_degree: 32, list_size: 40, pq_chunk_num: 8]
  ]

  @defaults [
    ivf_rabitq: [n_list: 1024, total_bits: 7, sample_count: 0],
    vamana: [
      max_degree: 64,
      search_list_size: 100,
      alpha: 1.2,
      saturate_graph: false,
      use_contiguous_memory: false,
      two_pass_build: true
    ],
    diskann: [max_degree: 100, list_size: 50, pq_chunk_num: 0]
  ]

  defp schema(index_opts, dimension \\ @dimension) do
    Schema.new("index_types")
    |> Schema.add_field("id", :string, primary_key: true)
    |> Schema.add_field("grp", :string)
    |> Schema.add_field("v", :vector_fp32, dimension: dimension, index: index_opts)
  end

  defp vector(i), do: for(j <- 1..@dimension, do: :math.sin(i * 0.37 + j))

  # Creates a collection from `schema(index_opts)` with `opts` passed to
  # `Collection.create/3`, inserts @doc_count docs in groups "g0".."g2",
  # then flushes and optimizes it.
  defp create_seeded(dir, name, index_opts, opts \\ []) do
    {:ok, coll} = Collection.create(Path.join(dir, name), schema(index_opts), opts)
    on_exit(fn -> Collection.drop(coll) end)

    docs =
      for i <- 0..(@doc_count - 1) do
        Document.new()
        |> Document.put_pk("#{i}")
        |> Document.put("id", "#{i}")
        |> Document.put("grp", "g#{rem(i, 3)}")
        |> Document.put("v", Vector.from_list(vector(i), :fp32))
      end

    assert {:ok, %{success: @doc_count}} = Collection.insert(coll, docs)
    assert :ok = Collection.flush(coll)
    assert :ok = Collection.optimize(coll)
    coll
  end

  defp field_index(coll) do
    {:ok, schema} = Collection.schema(coll)
    Enum.find(schema.fields, &(&1.name == "v")).index
  end

  defp query(coll) do
    Query.new()
    |> Query.field("v")
    |> Query.vector(vector(7))
    |> Query.top_k(@top_k)
    |> Query.execute(coll)
  end

  for {type, options} <- @options do
    test "#{type} round-trips and queries", %{test_dir: dir} do
      index_opts = [type: unquote(type), metric: :l2] ++ unquote(options)
      coll = create_seeded(dir, "c", index_opts)

      assert Map.take(field_index(coll), Keyword.keys(index_opts)) == Map.new(index_opts)
      assert {:ok, results} = query(coll)
      assert length(results) == @top_k
    end
  end

  for {type, defaults} <- @defaults do
    test "#{type} without options reads back zvec defaults", %{test_dir: dir} do
      {:ok, coll} = Collection.create(Path.join(dir, "c"), schema(type: unquote(type)))

      assert Map.take(field_index(coll), Keyword.keys(unquote(defaults))) ==
               Map.new(unquote(defaults))
    end
  end

  test "integer accepted for float option", %{test_dir: dir} do
    {:ok, coll} = Collection.create(Path.join(dir, "c"), schema(type: :vamana, alpha: 1))
    assert %{alpha: 1.0} = field_index(coll)
  end

  test "float overflow is rejected", %{test_dir: dir} do
    assert {:error, %Zvex.Error.Invalid.Argument{message: msg}} =
             Collection.create(Path.join(dir, "c"), schema(type: :vamana, alpha: 1.0e300))

    assert msg =~ "alpha"
  end

  test "ivf_rabitq rejects small dimension", %{test_dir: dir} do
    assert {:error, _} =
             Collection.create(Path.join(dir, "c"), schema([type: :ivf_rabitq], 32))
  end

  test "create_index adds a vamana index", %{test_dir: dir} do
    {:ok, coll} = Collection.create(Path.join(dir, "c"), schema(nil))

    assert :ok = Collection.create_index(coll, "v", type: :vamana, metric: :l2)
    assert %{type: :vamana} = field_index(coll)
  end
end
