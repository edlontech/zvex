defmodule Zvex.FtsIntegrationTest do
  use ExUnit.Case, async: false

  import Zvex.TestDir

  alias Zvex.Collection
  alias Zvex.Collection.Schema
  alias Zvex.Collection.Schema.IndexParams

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

      assert :ok = Collection.create_index(coll, "content", type: :fts, filters: [:lowercase])
      assert Collection.has_index?(coll, "content")
      assert %IndexParams{type: :fts, filters: [:lowercase]} = content_index(coll)
    end

    test "unknown tokenizer is rejected", %{test_dir: test_dir} do
      assert {:error, %Zvex.Error.Invalid.Argument{}} =
               Collection.create(
                 Path.join(test_dir, "coll"),
                 schema(type: :fts, tokenizer: :nope)
               )
    end
  end
end
