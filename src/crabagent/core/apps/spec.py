"""Revision-scoped page index, not an executable or importable app definition."""

from typing import Annotated, Literal

from pydantic import BaseModel, ConfigDict, Field, model_validator


class Strict(BaseModel):
    model_config = ConfigDict(extra="forbid", strict=True)


class Page(Strict):
    id: str = Field(pattern=r"^[a-z][a-z0-9_-]{0,63}$")
    title: str = Field(min_length=1, max_length=200)
    indices: list[Annotated[int, Field(ge=0)]] = Field(min_length=1, max_length=16)


class PageIndex(Strict):
    schemaVersion: Literal[2] = 2
    appId: str = Field(min_length=1)
    revision: int = Field(ge=1)
    title: str = Field(min_length=1, max_length=200)
    renderer: Literal["bindings", "tiles", "chart", "records", "daily"]
    demo: bool
    componentCount: int = Field(ge=1, le=16)
    pages: list[Page] = Field(min_length=1, max_length=16)

    @model_validator(mode="after")
    def validate_references(self):
        if len({p.id for p in self.pages}) != len(self.pages):
            raise ValueError("duplicate page id")
        if self.renderer not in ("bindings", "tiles") and self.componentCount != 1:
            raise ValueError("single-view renderer")
        if self.demo and self.renderer not in ("tiles", "chart"):
            raise ValueError("invalid demo renderer")
        indices = [i for page in self.pages for i in page.indices]
        if sorted(indices) != list(range(self.componentCount)):
            raise ValueError("each original component must occur exactly once")
        return self
