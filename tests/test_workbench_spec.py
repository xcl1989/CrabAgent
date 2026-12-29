from copy import deepcopy

import pytest
from pydantic import ValidationError

from crabagent.core.apps.spec import PageIndex
from crabagent.core.database import WorkbenchApp
from crabagent.serve.services.workbench_home import HOME
from crabagent.serve.services.workbench_spec import page_index


@pytest.mark.parametrize(
    "config,renderer,count",
    [
        (HOME, "daily", 1),
        (
            {
                "kind": "records",
                "fields": [{"label": "name", "type": "text", "required": True, "options": []}],
                "dueIndex": None,
            },
            "records",
            1,
        ),
        (
            {
                "kind": "live",
                "schema": {"tasks": ["secret"]},
                "bindings": [{"source": "tasks", "kind": "count"}, {"source": "tasks", "kind": "table"}],
            },
            "bindings",
            2,
        ),
        (
            {
                "demo": True,
                "chart": "line",
                "items": [{"label": "x", "values": [3]}],
                "unit": "",
                "tiles": [{"kind": "metric", "title": "M"}],
            },
            "tiles",
            1,
        ),
    ],
)
def test_legacy_projection(config, renderer, count):
    data = {**config, "title": "test"}
    row = WorkbenchApp(id="a", revision=3, data=deepcopy(data))
    result = page_index(row)
    assert result.renderer == renderer and result.revision == 3
    assert result.demo == data.get("demo", False)
    assert result.pages[0].indices == list(range(count))
    assert row.data == data and "secret" not in result.model_dump_json()


@pytest.mark.parametrize("second,index", [("main", 0), ("other", 1), ("other", 2), ("other", False)])
def test_invalid_page_references(second, index):
    with pytest.raises(ValidationError):
        PageIndex(
            appId="a",
            revision=1,
            title="Test",
            renderer="bindings",
            demo=False,
            componentCount=2,
            pages=[{"id": "main", "title": "A", "indices": [1]}, {"id": second, "title": "B", "indices": [index]}],
        )
