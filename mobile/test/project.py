"""Validate the generated project without accessing a developer account or device."""
import json
import plistlib
import subprocess
import xml.etree.ElementTree as ET
from pathlib import Path
root = Path(__file__).resolve().parents[1] / 'ios'
project = root / 'Domovoy.xcodeproj'
pbx = json.loads(subprocess.check_output(['plutil','-convert','json','-o','-',project/'project.pbxproj']))
o = pbx['objects']
targets = o[pbx['rootObject']]['targets']
app,widget = map(o.get,targets)
assert widget['productType']=='com.apple.product-type.app-extension'
assert o[app['dependencies'][0]]['target']==targets[1]
def config(target):
    configs=o[target['buildConfigurationList']]['buildConfigurations']
    assert [o[c]['name'] for c in configs]==['Debug','Release']
    return o[configs[0]]['buildSettings']
assert config(widget)['PRODUCT_BUNDLE_IDENTIFIER'].startswith(config(app)['PRODUCT_BUNDLE_IDENTIFIER']+'.')
for target in [app,widget]:
    plist=plistlib.loads((root/config(target)['INFOPLIST_FILE']).read_bytes())
    if target==app:
        assert plist['NSSupportsLiveActivities'] and plist['PhoneURL'].startswith('https://')
    else:
        assert plist['NSExtension']['NSExtensionPointIdentifier']=='com.apple.widgetkit-extension'
    files=[]
    for phase in target['buildPhases']:
        refs=[o[f]['fileRef'] for f in o[phase]['files']]
        if o[phase]['isa']=='PBXCopyFilesBuildPhase':
            assert refs==[widget['productReference']]
            continue
        files += [o[ref]['path'] for ref in refs]
    assert all((root/f).exists() for f in files)
    assert 'Shared/Signal.swift' in files and 'Shared/IslandAttributes.swift' in files
    if target==widget:
        assert 'Resources/hero@3x.png' in files and 'Resources/jump@3x.png' in files
    assert sum('@main' in (root/f).read_text() for f in files if f.endswith('.swift'))==1
scheme=ET.parse(project/'xcshareddata/xcschemes/Domovoy.xcscheme')
assert scheme.find('.//BuildableReference').get('BlueprintIdentifier')==targets[0]
print('App, extension, icons, source membership, plists, dependencies and scheme OK')
