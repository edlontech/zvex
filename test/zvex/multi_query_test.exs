defmodule Zvex.MultiQueryTest do
  use ExUnit.Case, async: true

  alias Zvex.MultiQuery
  alias Zvex.MultiQuery.SubQuery

  defp sub(field), do: SubQuery.new(field, [1.0, 0.0])

  describe "new/0" do
    test "new/0 returns defaults" do
      mq = MultiQuery.new()
      assert mq.sub_queries == []
      assert mq.top_k == 10
      assert mq.filter == nil
      assert mq.output_fields == []
      assert mq.include_vector == false
      assert mq.rerank == nil
    end
  end

  describe "add/2" do
    test "add/2 preserves insertion order" do
      mq =
        MultiQuery.new()
        |> MultiQuery.add(sub("a"))
        |> MultiQuery.add(sub("b"))
        |> MultiQuery.add(sub("c"))

      assert Enum.map(mq.sub_queries, & &1.field) == ["a", "b", "c"]
    end
  end

  describe "setters" do
    test "set top_k, filter, output_fields and include_vector" do
      mq =
        MultiQuery.new()
        |> MultiQuery.top_k(5)
        |> MultiQuery.filter("x > 1")
        |> MultiQuery.output_fields(["title"])
        |> MultiQuery.include_vector(true)

      assert %MultiQuery{
               top_k: 5,
               filter: "x > 1",
               output_fields: ["title"],
               include_vector: true
             } = mq
    end

    test "rrf/2 defaults rank_constant to 60" do
      assert MultiQuery.new() |> MultiQuery.rrf() |> Map.get(:rerank) == {:rrf, 60}
      assert MultiQuery.new() |> MultiQuery.rrf(rank_constant: 5) |> Map.get(:rerank) == {:rrf, 5}
    end

    test "weighted/2 converts integers to floats" do
      assert MultiQuery.new() |> MultiQuery.weighted([1, 2]) |> Map.get(:rerank) ===
               {:weighted, [1.0, 2.0]}
    end

    test "weighted/2 rejects non-numbers" do
      assert_raise ArgumentError, fn -> MultiQuery.weighted(MultiQuery.new(), [1.0, "x"]) end
    end
  end

  describe "to_native_map/1" do
    test "to_native_map/1 matches the native contract" do
      dense = sub("dense") |> SubQuery.hnsw(ef: 100)
      sparse = SubQuery.new("sparse", Zvex.Vector.from_sparse([3], [0.5], :sparse_fp32))

      mq =
        MultiQuery.new()
        |> MultiQuery.add(dense)
        |> MultiQuery.add(sparse)
        |> MultiQuery.weighted([0.7, 0.3])
        |> MultiQuery.output_fields(["title"])

      assert MultiQuery.to_native_map(mq) == %{
               sub_queries: [
                 %{
                   field: "dense",
                   vector: dense.vector,
                   num_candidates: 10,
                   params: {:hnsw, %{ef: 100}}
                 },
                 %{field: "sparse", vector: sparse.vector, num_candidates: 10, params: nil}
               ],
               top_k: 10,
               filter: nil,
               output_fields: ["title"],
               include_vector: false,
               rerank: {:weighted, [0.7, 0.3]}
             }
    end

    test "text sub-queries carry their fts text" do
      mq =
        MultiQuery.new()
        |> MultiQuery.add(sub("dense"))
        |> MultiQuery.add(SubQuery.match("content", "hi") |> SubQuery.fts(default_operator: :and))

      assert [dense, text] = MultiQuery.to_native_map(mq).sub_queries
      refute Map.has_key?(dense, :fts)

      assert %{
               field: "content",
               vector: nil,
               fts: {:match, "hi"},
               params: {:fts, %{default_operator: :and}}
             } = text
    end
  end
end
