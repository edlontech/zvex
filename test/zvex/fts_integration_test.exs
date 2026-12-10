defmodule Zvex.FtsIntegrationTest do
  use ExUnit.Case, async: false

  import Zvex.TestDir

  alias Zvex.Collection
  alias Zvex.Collection.Schema
  alias Zvex.Collection.Schema.IndexParams
  alias Zvex.Document
  alias Zvex.MultiQuery
  alias Zvex.MultiQuery.SubQuery
  alias Zvex.Query
  alias Zvex.Vector

  setup_all do
    Zvex.initialize()
    on_exit(fn -> if Zvex.initialized?(), do: Zvex.shutdown() end)
    :ok
  end

  setup :create_test_dir

  defp schema(content_index \\ [type: :fts, tokenizer: :standard, filters: [:lowercase]]) do
    Schema.new("fts_test")
    |> Schema.add_field("id", :string, primary_key: true)
    |> Schema.add_field("embedding", :vector_fp32,
      dimension: 4,
      index: [type: :hnsw, metric: :cosine]
    )
    |> Schema.add_field("content", :string, nullable: true, index: content_index)
    |> Schema.add_field("category", :string, index: [type: :invert])
  end

  defp new_collection(test_dir, name, schema) do
    {:ok, coll} = Collection.create(Path.join(test_dir, name), schema)
    on_exit(fn -> Collection.drop(coll) end)
    coll
  end

  defp content_index(coll) do
    {:ok, %Schema{fields: fields}} = Collection.schema(coll)
    Enum.find(fields, &(&1.name == "content")).index
  end

  @docs [
    {"ml", "Machine learning models learn from data", "tech", [1.0, 0.0, 0.0, 0.0]},
    {"dl", "Deep learning is a branch of machine learning", "tech", [0.9, 0.1, 0.0, 0.0]},
    {"cook", "Cooking pasta with fresh tomatoes", "food", [0.0, 1.0, 0.0, 0.0]},
    {"neural", "Neural networks and learning", "tech", [0.0, 0.0, 1.0, 0.0]},
    {"vs", "Vector search for machine retrieval", "tech", [0.0, 0.0, 0.0, 1.0]},
    {"school", "Learning at school is fun", "life", [0.5, 0.5, 0.0, 0.0]}
  ]

  # Docs from @docs plus two docs with no content ("empty1", "empty2").
  defp seeded_collection(test_dir) do
    coll = new_collection(test_dir, "coll", schema())

    docs =
      for {pk, content, category, vec} <- @docs do
        doc(pk, category, vec) |> Document.put("content", content)
      end

    empty = for pk <- ["empty1", "empty2"], do: doc(pk, "tech", [0.2, 0.2, 0.2, 0.2])

    assert {:ok, %{success: 8}} = Collection.insert(coll, docs ++ empty)
    assert :ok = Collection.flush(coll)
    coll
  end

  defp doc(pk, category, vec) do
    Document.new()
    |> Document.put_pk(pk)
    |> Document.put("id", pk)
    |> Document.put("category", category)
    |> Document.put("embedding", Vector.from_list(vec, :fp32))
  end

  defp text_query, do: Query.new() |> Query.field("content") |> Query.top_k(10)

  defp pks({:ok, results}), do: Enum.map(results, & &1.pk)

  describe "fts index" do
    test "creates a collection with an fts field", %{test_dir: test_dir} do
      assert {:ok, coll} = Collection.create(Path.join(test_dir, "coll"), schema())
      Collection.drop(coll)
    end

    test "fts params read back", %{test_dir: test_dir} do
      index = [
        type: :fts,
        tokenizer: :standard,
        filters: [:lowercase, :stemmer],
        extra_params: %{stemmer_lang: "english"}
      ]

      coll = new_collection(test_dir, "coll", schema(index))

      assert %IndexParams{
               type: :fts,
               tokenizer: :standard,
               filters: [:lowercase, :stemmer],
               extra_params: %{"stemmer_lang" => "english"}
             } = content_index(coll)
    end

    test "default fts params read back", %{test_dir: test_dir} do
      coll = new_collection(test_dir, "coll", schema(type: :fts))

      assert %IndexParams{
               type: :fts,
               tokenizer: :standard,
               filters: [:lowercase],
               extra_params: nil
             } =
               content_index(coll)
    end

    test "empty filters read back", %{test_dir: test_dir} do
      coll = new_collection(test_dir, "coll", schema(type: :fts, filters: []))
      assert %IndexParams{type: :fts, filters: []} = content_index(coll)
    end

    test "create_index adds an fts index", %{test_dir: test_dir} do
      schema =
        Schema.new("fts_test")
        |> Schema.add_field("id", :string, primary_key: true)
        |> Schema.add_field("content", :string)

      coll = new_collection(test_dir, "coll", schema)

      doc =
        Document.new()
        |> Document.put_pk("a")
        |> Document.put("id", "a")
        |> Document.put("content", "Indexed after insert")

      assert {:ok, %{success: 1}} = Collection.insert(coll, doc)

      assert :ok = Collection.create_index(coll, "content", type: :fts, filters: [:lowercase])
      assert Collection.has_index?(coll, "content")
      assert %IndexParams{type: :fts, filters: [:lowercase]} = content_index(coll)
      assert pks(text_query() |> Query.match("indexed") |> Query.execute(coll)) == ["a"]
    end

    test "unknown tokenizer is rejected", %{test_dir: test_dir} do
      assert {:error, %Zvex.Error.Invalid.Argument{}} =
               Collection.create(
                 Path.join(test_dir, "coll"),
                 schema(type: :fts, tokenizer: :nope)
               )
    end

    test "filter names with a NUL byte are rejected", %{test_dir: test_dir} do
      index = [type: :fts, filters: [:"lowercase\0bogus"]]

      assert {:error, %Zvex.Error.Invalid.Argument{}} =
               Collection.create(Path.join(test_dir, "coll"), schema(index))
    end
  end

  describe "query" do
    setup %{test_dir: test_dir}, do: %{coll: seeded_collection(test_dir)}

    test "fts hits are visible before optimize", %{coll: coll} do
      assert "cook" in pks(text_query() |> Query.match("pasta") |> Query.execute(coll))
    end

    test "match ranks by BM25", %{coll: coll} do
      assert {:ok, [first | _] = results} =
               text_query() |> Query.match("machine learning") |> Query.execute(coll)

      assert first.pk in ["ml", "dl"]
      assert Enum.all?(results, &(&1.score > 0))
      scores = Enum.map(results, & &1.score)
      assert scores == Enum.sort(scores, :desc)
      refute "cook" in Enum.map(results, & &1.pk)
    end

    test "query_string honors operators", %{coll: coll} do
      hits = pks(text_query() |> Query.query_string("+learning -machine") |> Query.execute(coll))
      assert Enum.sort(hits) == ["neural", "school"]

      phrase = pks(text_query() |> Query.query_string(~s("deep learning")) |> Query.execute(coll))
      assert phrase == ["dl"]
    end

    test "default_operator :and narrows results", %{coll: coll} do
      q = text_query() |> Query.match("machine learning")
      or_hits = pks(q |> Query.fts(default_operator: :or) |> Query.execute(coll))
      and_hits = pks(q |> Query.fts(default_operator: :and) |> Query.execute(coll))

      assert Enum.sort(and_hits) == ["dl", "ml"]
      assert MapSet.subset?(MapSet.new(and_hits), MapSet.new(or_hits))
      assert length(and_hits) < length(or_hits)
    end

    test "filter on another field narrows fts", %{coll: coll} do
      assert {:ok, results} =
               text_query()
               |> Query.match("learning")
               |> Query.filter("category = 'life'")
               |> Query.output_fields(["category"])
               |> Query.execute(coll)

      assert [%{pk: "school", fields: %{"category" => {_, "life"}}}] = results
    end

    test "repeated fts execution is stable", %{coll: coll} do
      q = text_query() |> Query.match("machine learning") |> Query.fts(default_operator: :and)
      assert {:ok, [_ | _]} = expected = Query.execute(q, coll)

      for _ <- 1..200, do: assert(Query.execute(q, coll) == expected)
    end

    test "punctuation-only match does not crash", %{coll: coll} do
      assert {:ok, []} = text_query() |> Query.match("!!!") |> Query.execute(coll)
    end

    test "nullable fts field skips null docs", %{coll: coll} do
      hits = pks(text_query() |> Query.match("learning machine") |> Query.execute(coll))
      assert hits != []
      refute Enum.any?(hits, &String.starts_with?(&1, "empty"))
    end

    test "hnsw params on the fts field are rejected", %{coll: coll} do
      assert {:error, %Zvex.Error.Invalid.Argument{}} =
               text_query()
               |> Query.match("learning")
               |> Query.hnsw(ef: 10)
               |> Query.execute(coll)
    end

    test "fts field in filter is rejected", %{coll: coll} do
      assert {:error, %Zvex.Error.Invalid.Argument{}} =
               text_query()
               |> Query.match("learning")
               |> Query.filter("content = 'x'")
               |> Query.execute(coll)
    end

    test "empty match is rejected", %{coll: coll} do
      assert {:error, %Zvex.Error.Invalid.Argument{}} =
               text_query() |> Query.match("") |> Query.execute(coll)
    end

    test "unknown default_operator is rejected", %{coll: coll} do
      assert {:error, %Zvex.Error.Invalid.Argument{message: message}} =
               text_query()
               |> Query.match("learning")
               |> Query.fts(default_operator: :xor)
               |> Query.execute(coll)

      assert message =~ "default_operator"
    end

    test "oversized match is rejected", %{coll: coll} do
      text = String.duplicate("a", 70_000)

      assert {:error, %Zvex.Error.Invalid.Argument{}} =
               text_query() |> Query.match(text) |> Query.execute(coll)
    end
  end

  describe "hybrid" do
    setup %{test_dir: test_dir}, do: %{coll: seeded_collection(test_dir)}

    # The vector sub-query returns only "ml" and "dl" (num_candidates 2), so
    # "cook" can only come from the text sub-query.
    defp hybrid(text_sub) do
      MultiQuery.new()
      |> MultiQuery.add(
        SubQuery.new("embedding", [1.0, 0.0, 0.0, 0.0])
        |> SubQuery.num_candidates(2)
      )
      |> MultiQuery.add(text_sub)
    end

    test "hybrid rrf returns text-only hits", %{coll: coll} do
      hits =
        pks(
          hybrid(SubQuery.match("content", "pasta"))
          |> MultiQuery.rrf()
          |> MultiQuery.execute(coll)
        )

      assert "cook" in hits
      assert "ml" in hits
    end

    test "hybrid weighted rerank", %{coll: coll} do
      assert {:ok, results} =
               hybrid(SubQuery.match("content", "pasta"))
               |> MultiQuery.weighted([0.5, 0.5])
               |> MultiQuery.execute(coll)

      assert "cook" in Enum.map(results, & &1.pk)
      assert Enum.all?(results, &(&1.score >= 0 and &1.score <= 1))
    end

    test "text sub-query with fts params", %{coll: coll} do
      text =
        SubQuery.query_string("content", "machine learning")
        |> SubQuery.fts(default_operator: :and)
        |> SubQuery.num_candidates(10)

      hits = pks(hybrid(text) |> MultiQuery.execute(coll))
      assert Enum.sort(hits) == ["dl", "ml"]
    end

    test "text sub-query with no hits", %{coll: coll} do
      hits = pks(hybrid(SubQuery.match("content", "zebra")) |> MultiQuery.execute(coll))
      assert Enum.sort(hits) == ["dl", "ml"]
    end
  end

  test "fts-only collection", %{test_dir: test_dir} do
    schema =
      Schema.new("fts_only")
      |> Schema.add_field("id", :string, primary_key: true)
      |> Schema.add_field("content", :string, index: [type: :fts])

    coll = new_collection(test_dir, "coll", schema)

    docs =
      for {pk, text} <- [{"a", "hello world"}, {"b", "goodbye moon"}] do
        Document.new()
        |> Document.put_pk(pk)
        |> Document.put("id", pk)
        |> Document.put("content", text)
      end

    assert {:ok, %{success: 2}} = Collection.insert(coll, docs)
    assert pks(text_query() |> Query.match("moon") |> Query.execute(coll)) == ["b"]
  end
end
