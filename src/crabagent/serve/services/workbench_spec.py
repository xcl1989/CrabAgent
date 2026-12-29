"""Project a previously authorized legacy app without reading its data sources."""

from crabagent.core.apps.spec import Page, PageIndex
from crabagent.core.database import WorkbenchApp
from crabagent.serve.services.workbench import AppInput
from crabagent.serve.services.workbench_records import Definition
from crabagent.serve.services.workbench_sources import Layout


def page_index(row: WorkbenchApp) -> PageIndex:
    config = dict(row.data)
    kind = config.pop("kind", None)
    demo = False
    count = 1
    if kind == "live":
        config.pop("schema", None)
        count = len(Layout.model_validate(config).bindings)
        renderer = "bindings"
    elif kind == "records":
        Definition.model_validate(config)
        renderer = "records"
    elif kind == "daily":
        renderer = "daily"
    elif kind is None:
        chart = AppInput.model_validate(config)
        demo = chart.demo
        count = len(chart.tiles) or 1
        renderer = "tiles" if chart.tiles else "chart"
    else:
        raise ValueError("unknown legacy app kind")
    return PageIndex(
        appId=row.id,
        revision=row.revision,
        title=config.get("title"),
        renderer=renderer,
        demo=demo,
        componentCount=count,
        pages=[Page(id="main", title=config.get("title"), indices=list(range(count)))],
    )
