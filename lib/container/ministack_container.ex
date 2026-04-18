# SPDX-License-Identifier: MIT
defmodule Testcontainers.MinistackContainer do
  @moduledoc """
  Provides functionality for creating and managing MiniStack container configurations.

  ## Examples

      {:ok, _} = Testcontainers.start_link()
      config = Testcontainers.MinistackContainer.new()
      {:ok, ministack} = Testcontainers.start_container(config)
      conn_opts = Testcontainers.MinistackContainer.connection_opts(ministack)

      {:ok, _} =
        ExAws.S3.put_bucket("my-bucket", "")
        |> ExAws.request(conn_opts)

  MiniStack features that launch real sidecar containers can mount the Docker socket:

      config =
        Testcontainers.MinistackContainer.new()
        |> Testcontainers.MinistackContainer.with_region("eu-west-1")
        |> Testcontainers.MinistackContainer.with_docker_socket(true)
  """

  alias Testcontainers.Container
  alias Testcontainers.ContainerBuilder
  alias Testcontainers.HttpWaitStrategy
  alias Testcontainers.MinistackContainer

  import Testcontainers.Container, only: [is_valid_image: 1]

  @default_image "ministackorg/ministack"
  @default_port 4566
  @default_wait_timeout 60_000
  @default_region "us-east-1"
  @default_access_key_id "test"
  @default_secret_access_key "test"
  @default_docker_socket_path "/var/run/docker.sock"

  @enforce_keys [:image, :port, :wait_timeout]
  defstruct [
    :image,
    :port,
    :wait_timeout,
    check_image: @default_image,
    region: nil,
    reuse: false,
    mount_docker_socket: false
  ]

  @doc """
  Creates a new `MinistackContainer` struct with default configurations.
  """
  def new,
    do: %__MODULE__{
      image: @default_image,
      wait_timeout: @default_wait_timeout,
      port: @default_port
    }

  @doc """
  Overrides the default image used for the MiniStack container.
  """
  def with_image(%__MODULE__{} = config, image) when is_binary(image) do
    %{config | image: image}
  end

  @doc """
  Overrides the default gateway port used for the MiniStack container.
  """
  def with_port(%__MODULE__{} = config, port) when is_integer(port) do
    %{config | port: port}
  end

  @doc """
  Overrides the default wait timeout used for the MiniStack container.
  """
  def with_wait_timeout(%__MODULE__{} = config, wait_timeout) when is_integer(wait_timeout) do
    %{config | wait_timeout: wait_timeout}
  end

  @doc """
  Sets `MINISTACK_REGION` for the MiniStack container.
  """
  def with_region(%__MODULE__{} = config, region) when is_binary(region) do
    %{config | region: region}
  end

  @doc """
  Set the regular expression to check the image validity.
  """
  def with_check_image(%__MODULE__{} = config, check_image) when is_valid_image(check_image) do
    %__MODULE__{config | check_image: check_image}
  end

  @doc """
  Set the reuse flag to reuse the container if it is already running.
  """
  def with_reuse(%__MODULE__{} = config, reuse) when is_boolean(reuse) do
    %__MODULE__{config | reuse: reuse}
  end

  @doc """
  Enables mounting the Docker socket into the MiniStack container.
  """
  def with_docker_socket(%__MODULE__{} = config, mount_docker_socket)
      when is_boolean(mount_docker_socket) do
    %__MODULE__{config | mount_docker_socket: mount_docker_socket}
  end

  @doc """
  Retrieves the default Docker image for the MiniStack container.
  """
  def default_image, do: @default_image

  @doc """
  Retrieves the default AWS region used for MiniStack clients.
  """
  def default_region, do: @default_region

  @doc """
  Retrieves the default AWS access key id used for MiniStack clients.
  """
  def default_access_key_id, do: @default_access_key_id

  @doc """
  Retrieves the default AWS secret access key used for MiniStack clients.
  """
  def default_secret_access_key, do: @default_secret_access_key

  @doc """
  Retrieves the default Docker socket path mounted into the container.
  """
  def default_docker_socket_path, do: @default_docker_socket_path

  @doc """
  Returns the port on the _host machine_ where the MiniStack container is listening.
  """
  def port(%Container{} = container) do
    gateway_port =
      case container.environment[:GATEWAY_PORT] do
        nil -> @default_port
        port when is_binary(port) -> String.to_integer(port)
      end

    Testcontainers.get_port(container, gateway_port)
  end

  @doc """
  Generates the connection URL for accessing MiniStack.
  """
  def connection_url(%Container{} = container) do
    "http://#{Testcontainers.get_host(container)}:#{port(container)}"
  end

  @doc """
  Generates connection options compatible with `ExAws.request/2`.
  """
  def connection_opts(%Container{} = container) do
    [
      port: port(container),
      scheme: "http://",
      host: Testcontainers.get_host(container),
      region: container.environment[:MINISTACK_REGION] || default_region(),
      access_key_id: container.environment[:AWS_ACCESS_KEY_ID] || default_access_key_id(),
      secret_access_key: container.environment[:AWS_SECRET_ACCESS_KEY] || default_secret_access_key()
    ]
  end

  defimpl ContainerBuilder do
    import Container

    @spec build(%MinistackContainer{}) :: %Container{}
    @impl true
    def build(%MinistackContainer{} = config) do
      new(config.image)
      |> with_exposed_port(config.port)
      |> with_environment(:GATEWAY_PORT, "#{config.port}")
      |> with_environment(:AWS_ACCESS_KEY_ID, MinistackContainer.default_access_key_id())
      |> with_environment(:AWS_SECRET_ACCESS_KEY, MinistackContainer.default_secret_access_key())
      |> then(&maybe_set_region(&1, config.region))
      |> then(&maybe_mount_docker_socket(&1, config.mount_docker_socket))
      |> with_waiting_strategy(
        HttpWaitStrategy.new("/_ministack/health", config.port,
          status_code: 200,
          timeout: config.wait_timeout
        )
      )
      |> with_check_image(config.check_image)
      |> with_reuse(config.reuse)
      |> valid_image!()
    end

    @impl true
    def after_start(_config, _container, _conn), do: :ok

    defp maybe_set_region(container, nil), do: container

    defp maybe_set_region(container, region) do
      with_environment(container, :MINISTACK_REGION, region)
    end

    defp maybe_mount_docker_socket(container, false), do: container

    defp maybe_mount_docker_socket(container, true) do
      with_bind_mount(
        container,
        MinistackContainer.default_docker_socket_path(),
        MinistackContainer.default_docker_socket_path(),
        "rw"
      )
    end
  end
end
