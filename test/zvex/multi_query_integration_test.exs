defmodule Zvex.MultiQueryIntegrationTest do
  use ExUnit.Case, async: false

  import Zvex.TestDir

  alias Zvex.Collection
  alias Zvex.Collection.Schema
  alias Zvex.Document
  alias Zvex.MultiQuery
  alias Zvex.MultiQuery.SubQuery
  alias Zvex.Vector

  setup_all do
    Zvex.initialize()
    on_exit(fn -> if Zvex.initialized?(), do: Zvex.shutdown() end)
    :ok
  end

  setup :create_test_dir
  setup :create_collection

  defp schema do
    Schema.new("multi_query_test")
    |> Schema.add_field("id", :string, primary_key: true)
    |> Schema.add_field("dense", :vector_fp32, dimension: 4, index: [type: :hnsw, metric: :l2])
    |> Schema.add_field("dense2", :vector_fp32, dimension: 4, index: [type: :hnsw, metric: :l2])
    |> Schema.add_field("sparse", :sparse_vector_fp32,
      dimension: 1000,
      index: [type: :hnsw, metric: :ip]
    )
    |> Schema.add_field("category", :string, nullable: true)
  end

  defp create_collection(%{test_dir: test_dir}) do
    {:ok, coll} = Collection.create(Path.join(test_dir, "coll"), schema())
    on_exit(fn -> Collection.drop(coll) end)
    seed(coll)
    %{collection: coll}
  end

  # doc-N has dense = e_N, dense2 = e_(5-N), sparse = {N: 1.0}.
  defp seed(coll) do
    docs =
      for {n, category} <- [{1, "science"}, {2, "tech"}, {3, "science"}, {4, "art"}] do
        id = "doc-#{n}"

        Document.new()
        |> Document.put_pk(id)
        |> Document.put("id", id)
        |> Document.put("dense", Vector.from_list(unit(n), :fp32))
        |> Document.put("dense2", Vector.from_list(unit(5 - n), :fp32))
        |> Document.put("sparse", Vector.from_sparse([n], [1.0], :sparse_fp32))
        |> Document.put("category", category)
      end

    assert {:ok, %{success: 4}} = Collection.insert(coll, docs)
    assert :ok = Collection.flush(coll)
  end

  defp unit(n), do: for(i <- 1..4, do: if(i == n, do: 1.0, else: 0.0))

  defp dense_e1, do: SubQuery.new("dense", unit(1))
  defp dense2_e1, do: SubQuery.new("dense2", unit(1))

  defp two_dense,
    do: MultiQuery.new() |> MultiQuery.add(dense_e1()) |> MultiQuery.add(dense2_e1())

  describe "fusion" do
    test "dense + dense2 with default rerank returns results sorted by descending score", %{
      collection: coll
    } do
      assert {:ok, [_, _ | _] = results} = MultiQuery.execute(two_dense(), coll)
      scores = Enum.map(results, & &1.score)
      assert scores == Enum.sort(scores, :desc)
    end

    test "dense + sparse returns a document found only by the sparse sub-query", %{
      collection: coll
    } do
      mq =
        MultiQuery.new()
        |> MultiQuery.add(dense_e1() |> SubQuery.num_candidates(1))
        |> MultiQuery.add(
          SubQuery.new("sparse", Vector.from_sparse([3], [1.0], :sparse_fp32))
          |> SubQuery.num_candidates(1)
        )

      assert {:ok, results} = MultiQuery.execute(mq, coll)
      pks = Enum.map(results, & &1.pk)
      assert "doc-1" in pks
      assert "doc-3" in pks
    end

    test "weighted rerank changes the top result", %{collection: coll} do
      first_pk = fn weights ->
        {:ok, [top | _]} = two_dense() |> MultiQuery.weighted(weights) |> MultiQuery.execute(coll)
        top.pk
      end

      assert first_pk.([1.0, 0.0]) == "doc-1"
      assert first_pk.([0.0, 1.0]) == "doc-4"
    end

    test "rrf with explicit rank_constant runs", %{collection: coll} do
      assert {:ok, [_ | _]} =
               two_dense() |> MultiQuery.rrf(rank_constant: 1) |> MultiQuery.execute(coll)
    end
  end

  describe "shared settings" do
    test "filter restricts results", %{collection: coll} do
      assert {:ok, [_ | _] = results} =
               two_dense()
               |> MultiQuery.filter("category = 'science'")
               |> MultiQuery.execute(coll)

      assert Enum.all?(results, &match?({:string, "science"}, &1.fields["category"]))
    end

    test "output_fields restricts fields", %{collection: coll} do
      assert {:ok, [result | _]} =
               two_dense() |> MultiQuery.output_fields(["category"]) |> MultiQuery.execute(coll)

      assert Map.has_key?(result.fields, "category")
      refute Map.has_key?(result.fields, "id")
    end

    test "include_vector returns vectors", %{collection: coll} do
      assert {:ok, [result | _]} =
               two_dense() |> MultiQuery.include_vector(true) |> MultiQuery.execute(coll)

      assert match?({:vector_fp32, _}, result.fields["dense"])
    end

    test "top_k limits the fused result count", %{collection: coll} do
      assert {:ok, [_]} = two_dense() |> MultiQuery.top_k(1) |> MultiQuery.execute(coll)
    end
  end

  describe "errors" do
    test "fewer than two sub-queries returns error", %{collection: coll} do
      mq = MultiQuery.new() |> MultiQuery.add(dense_e1())
      assert {:error, %Zvex.Error.Invalid.Argument{}} = MultiQuery.execute(mq, coll)
    end

    test "flat params on an HNSW field return a type mismatch", %{collection: coll} do
      mq =
        MultiQuery.new()
        |> MultiQuery.add(SubQuery.flat(dense_e1()))
        |> MultiQuery.add(dense2_e1())

      assert {:error, %Zvex.Error.Invalid.Argument{message: message}} =
               MultiQuery.execute(mq, coll)

      assert message =~ "got FLAT"
    end

    test "unknown field returns error", %{collection: coll} do
      mq =
        MultiQuery.new()
        |> MultiQuery.add(dense_e1())
        |> MultiQuery.add(SubQuery.new("nope", unit(1)))

      assert {:error, %{__exception__: true}} = MultiQuery.execute(mq, coll)
    end

    test "weights count mismatch returns error", %{collection: coll} do
      mq = two_dense() |> MultiQuery.weighted([0.5, 0.3, 0.2])
      assert {:error, %Zvex.Error.Invalid.Argument{}} = MultiQuery.execute(mq, coll)
    end

    test "empty vector tuple returns error", %{collection: coll} do
      bad = %SubQuery{field: "dense2", vector: {}}
      mq = MultiQuery.new() |> MultiQuery.add(dense_e1()) |> MultiQuery.add(bad)
      assert {:error, %Zvex.Error.Invalid.Argument{}} = MultiQuery.execute(mq, coll)
    end

    test "improper sub_queries list returns error", %{collection: coll} do
      %{sub_queries: [a, b]} = map = MultiQuery.to_native_map(two_dense())

      assert {:error, {:invalid_argument, _}} =
               Zvex.Native.collection_multi_query(coll.ref, %{map | sub_queries: [a, b | :bad]})
    end

    test "sparse vector on dense field returns error", %{collection: coll} do
      mq =
        MultiQuery.new()
        |> MultiQuery.add(dense_e1())
        |> MultiQuery.add(SubQuery.new("dense2", Vector.from_sparse([1], [1.0], :sparse_fp32)))

      assert {:error, %{__exception__: true}} = MultiQuery.execute(mq, coll)
      assert {:ok, _} = MultiQuery.execute(two_dense(), coll)
    end

    test "mismatched sparse sizes return error", %{collection: coll} do
      bad = %SubQuery{field: "sparse", vector: {:sparse, <<1::unsigned-little-32>>, <<>>}}
      mq = MultiQuery.new() |> MultiQuery.add(dense_e1()) |> MultiQuery.add(bad)
      assert {:error, %Zvex.Error.Invalid.Argument{}} = MultiQuery.execute(mq, coll)
    end

    test "non-boolean include_vector returns error", %{collection: coll} do
      map = %{MultiQuery.to_native_map(two_dense()) | include_vector: "yes"}
      assert {:error, {:invalid_argument, _}} = Zvex.Native.collection_multi_query(coll.ref, map)
    end

    test "returns error when collection is closed", %{collection: coll} do
      :ok = Collection.close(coll)

      assert {:error, %Zvex.Error.Invalid.FailedPrecondition{}} =
               MultiQuery.execute(two_dense(), coll)
    end

    test "execute! raises on error", %{collection: coll} do
      mq = MultiQuery.new() |> MultiQuery.add(dense_e1())
      assert_raise Zvex.Error.Invalid.Argument, fn -> MultiQuery.execute!(mq, coll) end
    end
  end
end
