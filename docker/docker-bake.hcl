variable "MCP_VERSION" {
  default = "2.0.0"
}

variable "DEBIAN_RELEASE" {
  default = "trixie"
}

variable "BIOCARTOON_VERSION" {
  default = "1.2.0"
}

variable "ALPINE_VERSION" {
  default = "3.21"
}

variable "INKSCAPE_DOCKERHUB_REPO" {
  default = "andreassag/inkscape-mcp"
}

variable "INKSCAPE_GHCR_REPO" {
  default = "ghcr.io/andreassag/inkscape-mcp"
}

variable "BIOCARTOON_DOCKERHUB_REPO" {
  default = "andreassag/biocartoon-mcp"
}

variable "BIOCARTOON_GHCR_REPO" {
  default = "ghcr.io/andreassag/biocartoon-mcp"
}

function "major" {
  params = [ver]
  result = split(".", ver)[0]
}

function "format_inkscape_tags" {
  params = [repo, release, mcp_version]
  result = [
    "${repo}:v${mcp_version}-debian-${release}-slim",
    "${repo}:v${mcp_version}-${release}",
    "${repo}:v${mcp_version}",
    "${repo}:debian-${release}-slim",
    "${repo}:${release}",
    "${repo}:latest"
  ]
}

function "format_biocartoon_tags" {
  params = [repo, alpine_ver, biocartoon_ver]
  result = [
    "${repo}:v${biocartoon_ver}-alpine${alpine_ver}",
    "${repo}:v${biocartoon_ver}-alpine${major(alpine_ver)}",
    "${repo}:v${biocartoon_ver}",
    "${repo}:alpine${alpine_ver}",
    "${repo}:alpine${major(alpine_ver)}",
    "${repo}:alpine",
    "${repo}:latest"
  ]
}

group "default" {
  targets = ["inkscape-mcp", "biocartoon-mcp"]
}

target "inkscape-mcp" {
  context    = "docker/inkscape"
  dockerfile = "Dockerfile"

  args = {
    DEBIAN_RELEASE = DEBIAN_RELEASE
    MCP_VERSION    = MCP_VERSION
  }

  platforms = [
    "linux/amd64",
    "linux/arm64"
  ]

  tags = concat(
    format_inkscape_tags(INKSCAPE_DOCKERHUB_REPO, DEBIAN_RELEASE, MCP_VERSION),
    format_inkscape_tags(INKSCAPE_GHCR_REPO, DEBIAN_RELEASE, MCP_VERSION)
  )
}

target "biocartoon-mcp" {
  context    = "docker/biocartoon"
  dockerfile = "Dockerfile"

  args = {
    ALPINE_VERSION     = ALPINE_VERSION
    BIOCARTOON_VERSION = BIOCARTOON_VERSION
  }

  platforms = [
    "linux/amd64",
    "linux/arm64"
  ]

  tags = concat(
    format_biocartoon_tags(BIOCARTOON_DOCKERHUB_REPO, ALPINE_VERSION, BIOCARTOON_VERSION),
    format_biocartoon_tags(BIOCARTOON_GHCR_REPO, ALPINE_VERSION, BIOCARTOON_VERSION)
  )
}
