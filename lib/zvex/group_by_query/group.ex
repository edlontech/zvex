defmodule Zvex.GroupByQuery.Group do
  @moduledoc """
  One group of results from a `Zvex.GroupByQuery`.

  - `:value` is zvec's string form of the group field value (`""` for null).
  - `:results` are the group's `Zvex.Query.Result` structs, ordered by score.
  """

  defstruct value: "", results: []

  @typedoc "A group of results sharing one group field value."
  @type t :: %__MODULE__{value: String.t(), results: [Zvex.Query.Result.t()]}

  @doc false
  @spec from_native({String.t(), [map()]}) :: t()
  def from_native({value, results}) do
    %__MODULE__{value: value, results: Enum.map(results, &Zvex.Query.Result.from_native/1)}
  end
end
