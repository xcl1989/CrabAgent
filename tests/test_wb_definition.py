from copy import deepcopy

import pytest
from pydantic import ValidationError

from crabagent.core.apps.definition import Spec, check_evolution, validate_values


def data():
    return {
        "schemaVersion": 2,
        "title": "App",
        "tables": [
            {
                "id": "t",
                "label": "T",
                "fields": [
                    {"id": "f", "label": "F", "type": "number", "required": True},
                    {"id": "d", "label": "Date", "type": "date"},
                ],
            }
        ],
        "pages": [
            {
                "id": "p",
                "label": "P",
                "blocks": [
                    {"id": "l", "label": "Live", "kind": "live", "index": 0},
                    {"id": "g", "label": "Goal", "kind": "goal", "ref": "l", "target": 1},
                    {"id": "r", "label": "Records", "kind": "records", "ref": "t"},
                    {"id": "j", "label": "Jump", "kind": "jump", "ref": "p"},
                ],
            }
        ],
    }


def test_valid_and_values():
    spec = Spec.model_validate(data())
    table = spec.tables[0]
    validate_values(table, {"f": "1.5", "d": "2024-02-29"})
    validate_values(table, {}, partial=True)
    for bad in ({}, {"f": ""}, {"f": "NaN"}, {"f": "1", "d": "2023-02-29"}, {"f": "1", "x": "x"}, {"f": 1}):
        with pytest.raises(ValueError):
            validate_values(table, bad)
    with pytest.raises(ValueError):
        validate_values(table, {"f": ""}, partial=True)


@pytest.mark.parametrize(
    "change",
    [
        lambda x: x.update(extra=1),
        lambda x: x.update(schemaVersion=True),
        lambda x: x["tables"][0]["fields"][0].update(required=1),
        lambda x: x["tables"][0]["fields"][0].update(id="p"),
        lambda x: x["pages"][0]["blocks"][0].update(id="非ASCII"),
        lambda x: x["pages"][0]["blocks"][1].update(ref="r"),
        lambda x: x["pages"][0]["blocks"][1].update(target=float("inf")),
        lambda x: x["pages"][0]["blocks"][2].update(ref="missing"),
        lambda x: x["pages"][0]["blocks"][3].update(ref="missing"),
        lambda x: x["pages"][0]["blocks"][0].update(index=-1),
        lambda x: x["pages"][0]["blocks"][0].update(text="unexpected"),
    ],
)
def test_invalid_specs(change):
    x = data()
    change(x)
    with pytest.raises(ValidationError):
        Spec.model_validate(x)


def test_evolution():
    original = data()
    old = Spec.model_validate(original)
    x = deepcopy(original)
    x["pages"].append({"id": "p2", "label": "Other", "blocks": [x["pages"][0]["blocks"].pop(2)]})
    check_evolution(old, Spec.model_validate(x))
    x = deepcopy(original)
    x["tables"][0]["fields"].pop(0)
    check_evolution(old, Spec.model_validate(x))
    x = deepcopy(original)
    x["tables"][0]["fields"][0]["type"] = "text"
    with pytest.raises(ValueError):
        check_evolution(old, Spec.model_validate(x))
    x = deepcopy(original)
    field = x["tables"][0]["fields"].pop(0)
    x["tables"].append({"id": "t2", "label": "T2", "fields": [field]})
    with pytest.raises(ValueError):
        check_evolution(old, Spec.model_validate(x))
    x = deepcopy(original)
    x["tables"][0]["fields"][0]["id"] = "new"
    x["pages"].append({"id": "f", "label": "Reused", "blocks": []})
    with pytest.raises(ValueError):
        check_evolution(old, Spec.model_validate(x))
