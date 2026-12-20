"""Build a generic URL-only Share Sheet Shortcut without including local preferences."""
from pathlib import Path
import plistlib
import uuid

def identity(n):
    return str(uuid.uuid5(uuid.NAMESPACE_DNS, 'local.current.handoff.'+str(n))).upper()

def attachment(source):
    return {'WFSerializationType':'WFTextTokenAttachment','Value':source}

def text(source,prefix='',suffix=''):
    return {'WFSerializationType':'WFTextTokenString','Value':{
        'string':prefix+'\ufffc'+suffix,'attachmentsByRange':{'{'+str(len(prefix))+', 1}':source}}}

def output(n,label):
    return {'Type':'ActionOutput','OutputUUID':identity(n),'OutputName':label}

def action(n,identifier,**params):
    return {'WFWorkflowActionIdentifier':'is.workflow.actions.'+identifier,
            'WFWorkflowActionParameters':dict(UUID=identity(n),**params)}

actions=[
    action(1,'gettext',WFTextActionText=text({'Type':'ExtensionInput'})),
    action(2,'date',WFDateActionMode='Current Date'),
    action(3,'format.date',WFDate=attachment(output(2,'Date')),WFDateFormatStyle='Custom',
           WFDateFormat='yyyyMMdd-HHmmss-SSS'),
    action(4,'setitemname',WFInput=attachment(output(1,'Text')),
           WFName=text(output(3,'Formatted Date'),'Current-','.txt')),
    action(5,'documentpicker.save',WFInput=attachment(output(4,'Renamed Item')),
           WFAskWhereToSave=True,WFSaveFileOverwrite=False)
]
workflow=dict(WFWorkflowActions=actions, WFWorkflowTypes=['ActionExtension'],
              WFWorkflowInputContentItemClasses=['WFURLContentItem'],
              WFWorkflowOutputContentItemClasses=[],WFWorkflowHasOutputFallback=False,
              WFWorkflowIcon=dict(WFWorkflowIconStartColor=431817727,WFWorkflowIconGlyphNumber=59412),
              WFWorkflowImportQuestions=[], WFWorkflowMinimumClientVersion=900,
              WFWorkflowMinimumClientVersionString='900')
target=Path('.build/Send to Current.shortcut')
target.parent.mkdir(exist_ok=True)
target.write_bytes(plistlib.dumps(workflow,fmt=plistlib.FMT_BINARY))
