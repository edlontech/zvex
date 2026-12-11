defmodule Zvex.GroupByQueryTest do
  use ExUnit.Case, async: true

  alias Zvex.GroupByQuery
  alias Zvex.GroupByQuery.Group

  defp query, do: GroupByQuery.new("embedding", [1.0, 0.0, 0.0, 0.0], by: "category")

  describe "new/3" do
    test "list becomes fp32 dense vector" do
      assert GroupByQuery.new("e", [1.0, 2.0], by: "g").vector ==
               <<1.0::little-float-32, 2.0::little-float-32>>
    end

    test "dense Vector stores its data" do
      vec = Zvex.Vector.from_list([1.0, 2.0], :fp16)
      assert GroupByQuery.new("e", vec, by: "g").vector == vec.data
    end

    test "sparse vector raises" do
      vec = Zvex.Vector.from_sparse([3], [0.5], :sparse_fp32)
      assert_raise ArgumentError, fn -> GroupByQuery.new("e", vec, by: "g") end
    end

    test "missing :by raises" do
      assert_raise KeyError, fn -> GroupByQuery.new("e", [1.0], []) end
    end

    test "non-binary :by raises" do
      assert_raise ArgumentError, fn -> GroupByQuery.new("e", [1.0], by: :g) end
    end

    test "new/3 sets defaults" do
      assert %GroupByQuery{
               field: "embedding",
               group_by: "category",
               groups: 2,
               per_group: 3,
               filter: nil,
               output_fields: [],
               include_vector: false,
               params: nil
             } = query()
    end
  end

  describe "setters" do
    test "set groups, per_group, filter, output_fields and include_vector" do
      q =
        query()
        |> GroupByQuery.groups(5)
        |> GroupByQuery.per_group(4)
        |> GroupByQuery.filter("year > 2020")
        |> GroupByQuery.output_fields(["title"])
        |> GroupByQuery.include_vector(true)

      assert %GroupByQuery{
               groups: 5,
               per_group: 4,
               filter: "year > 2020",
               output_fields: ["title"],
               include_vector: true
             } = q
    end

    test "groups and per_group reject 0" do
      assert_raise FunctionClauseError, fn -> GroupByQuery.groups(query(), 0) end
      assert_raise FunctionClauseError, fn -> GroupByQuery.per_group(query(), 0) end
    end

    test "groups and per_group reject values beyond u32" do
      assert_raise FunctionClauseError, fn -> GroupByQuery.groups(query(), 0x1_0000_0000) end
    end

    test "last params wins" do
      assert query() |> GroupByQuery.hnsw(ef: 50) |> GroupByQuery.flat() |> Map.get(:params) ==
               {:flat, []}
    end

    test "ivf_rabitq stores params tuple" do
      assert GroupByQuery.ivf_rabitq(query(), nprobe: 4).params == {:ivf_rabitq, [nprobe: 4]}
    end
  end

  describe "to_native_map/1" do
    test "to_native_map/1 matches the native contract" do
      q =
        query()
        |> GroupByQuery.groups(5)
        |> GroupByQuery.per_group(3)
        |> GroupByQuery.filter("year > 2020")
        |> GroupByQuery.output_fields(["title"])
        |> GroupByQuery.include_vector(true)
        |> GroupByQuery.hnsw(ef: 100)

      assert GroupByQuery.to_native_map(q) == %{
               field: "embedding",
               vector: q.vector,
               group_by: "category",
               groups: 5,
               per_group: 3,
               filter: "year > 2020",
               output_fields: ["title"],
               include_vector: true,
               params: {:hnsw, %{ef: 100}}
             }
    end
  end

  describe "inspect" do
    test "inspect shows field, group-by field and vector size" do
      assert inspect(query()) ==
               ~s(#Zvex.GroupByQuery<field: "embedding", by: "category", groups: 2, per_group: 3, vector: <16 bytes>>)
    end
  end

  describe "Group.from_native/1" do
    test "Group.from_native/1 builds Query.Result structs" do
      assert %Group{value: "a", results: [%Zvex.Query.Result{pk: "1", score: 0.5}]} =
               Group.from_native({"a", [%{pk: "1", score: 0.5, doc_id: 0, fields: []}]})
    end
  end
end
