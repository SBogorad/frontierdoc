defmodule FrontierDoc.Web.S01S16Store do
  @moduledoc """
  In-memory state for the S-01/S-16 HTTP contour (dev/v0.1.0).

  Registered under the application supervisor: a route that calls a named
  GenServer works in production, not only in ExUnit setup.
  """

  use GenServer

  @doc "Starts the store linked under the application supervisor."
  def start_link(_opts), do: GenServer.start_link(__MODULE__, %{}, name: __MODULE__)

  @impl true
  def init(_opts), do: {:ok, %{graph: new_graph(), documents: %{}}}

  defp new_graph, do: FrontierDoc.S16ProcessGraph.Domain.ProcessGraph.new()

  @doc "Returns the current process graph."
  def graph, do: GenServer.call(__MODULE__, :graph)

  @doc "Replaces the graph (import/manual edit)."
  def put_graph(graph), do: GenServer.call(__MODULE__, {:put_graph, graph})

  @doc "Stores a document card and returns it."
  def put_doc(doc), do: GenServer.call(__MODULE__, {:put_doc, doc})

  @doc "Reads a document card by id."
  def get_doc(doc_id), do: GenServer.call(__MODULE__, {:get_doc, doc_id})

  @doc "Lists all stored document cards (for ACL-filtered search)."
  def all_docs, do: GenServer.call(__MODULE__, :all_docs)

  @impl true
  def handle_call(:graph, _from, state), do: {:reply, state.graph, state}

  def handle_call({:put_graph, graph}, _from, state) do
    {:reply, graph, %{state | graph: graph}}
  end

  def handle_call({:put_doc, doc}, _from, state) do
    {:reply, doc, put_in(state.documents[Map.get(doc, "doc_id")], doc)}
  end

  def handle_call({:get_doc, doc_id}, _from, state) do
    {:reply, Map.get(state.documents, doc_id), state}
  end

  def handle_call(:all_docs, _from, state) do
    {:reply, Map.values(state.documents), state}
  end
end
