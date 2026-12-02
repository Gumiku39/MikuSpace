"""Generate a system-actions-only Shortcut which also works after re-signing."""
import plistlib
import sys
import uuid
from pathlib import Path

actions = []

def action(name, **parameters):
    identifier = str(uuid.uuid4()).upper()
    actions.append({"WFWorkflowActionIdentifier": "is.workflow.actions." + name,
                    "WFWorkflowActionParameters": {"UUID": identifier, **parameters}})
    return identifier

def output(identifier, name):
    return {"Type": "ActionOutput", "OutputUUID": identifier, "OutputName": name}

def token(variable):
    return {"WFSerializationType": "WFTextTokenAttachment", "Value": variable}

screen = action("takescreenshot")
text = action("extracttextfromimage", WFInput=token(output(screen, "Screenshot")))
encoded = action("base64encode", WFInput=token(output(text, "Text from Image")),
                 WFEncodeMode="Encode", WFEncodeLineBreakMode="None")
prefix = "mikuspace://receipt#"
url = action("url", WFURL={"WFSerializationType": "WFTextTokenString",
             "Value": {"string": prefix + "\ufffc", "attachmentsByRange": {
                 "{%d, 1}" % len(prefix): output(encoded, "Base64 Encoded")}}})
action("openurl", WFInput=token(output(url, "URL")))
workflow = {"WFWorkflowClientVersion": "3030.0.4", "WFWorkflowMinimumClientVersion": 900,
            "WFWorkflowIcon": {"WFWorkflowIconStartColor": 463140863, "WFWorkflowIconGlyphNumber": 61440},
            "WFWorkflowTypes": [], "WFWorkflowInputContentItemClasses": [], "WFWorkflowActions": actions}
Path(sys.argv[1]).write_bytes(plistlib.dumps(workflow))
