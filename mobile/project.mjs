// Generate a self-contained Xcode project from this folder, without XcodeGen, CocoaPods or a global install.
import {mkdirSync, writeFileSync, copyFileSync} from 'node:fs'
import {fileURLToPath} from 'node:url'
import {join} from 'node:path'
import {createHash} from 'node:crypto'

const url = new URL(process.argv[2])
if (url.protocol !== 'https:' || !/^[a-z0-9-]+--[0-9]+\.getbb\.app$/.test(url.hostname)
    || url.port || url.href !== url.origin+'/') throw Error('Expected root URL of your BB Connect share')

const root = fileURLToPath(new URL('ios/',import.meta.url))
const project = join(root,'Domovoy.xcodeproj')
const resources = join(root,'Resources')
mkdirSync(join(project,'xcshareddata/xcschemes'),{recursive:true})
mkdirSync(resources,{recursive:true})
for (const name of ['hero','jump']) {
  copyFileSync(new URL('web/'+name+'.png',import.meta.url),join(resources,name+'@3x.png'))
}
const icons = join(resources, 'Icons.xcassets')
mkdirSync(join(icons,'AppIcon.appiconset'),{recursive:true})
copyFileSync(new URL('web/icon.png',import.meta.url),join(icons,'AppIcon.appiconset/icon.png'))
const info = {version:1,author:'xcode'}
writeFileSync(join(icons,'Contents.json'),JSON.stringify({info}))
writeFileSync(join(icons,'AppIcon.appiconset/Contents.json'),JSON.stringify({info,
  images:[{filename:'icon.png',idiom:'universal',platform:'ios',size:'1024x1024'}]}))

const id = name=>createHash('sha256').update(name).digest('hex').slice(0,24).toUpperCase()
const objects = {}
function add(key,isa,values){
  if(objects[id(key)]) throw Error('Duplicate '+key)
  objects[id(key)]={isa,...values}
  return id(key)
}
function print(value) {
  if(Array.isArray(value))return '('+value.map(print).join(', ')+')'
  if(value!==null && typeof value==='object')return '{\n'+Object.entries(value)
    .map(([k,v])=>k+' = '+print(v)+';').join('\n')+'\n}'
  return /^([0-9A-F]{24}|[A-Za-z0-9_]+)$/.test(value)?String(value):JSON.stringify(value)
}
function config(key,settings) {
  const buildConfigurations = ['Debug','Release'].map(name=>add(key+name,'XCBuildConfiguration',{
    name, buildSettings:{...settings,...(key==='root' ? {
      SWIFT_OPTIMIZATION_LEVEL:name==='Debug'?'-Onone':'-O',
      DEBUG_INFORMATION_FORMAT:name==='Debug'?'dwarf':'dwarf-with-dsym'
    } : {})}
  }))
  return add(key+'config','XCConfigurationList',{buildConfigurations,defaultConfigurationIsVisible:0,defaultConfigurationName:'Release'})
}
const mainFiles=[]
function ref(path,type){
  if(!objects[id(path)]) mainFiles.push(add(path,'PBXFileReference',{lastKnownFileType:type,path,sourceTree:'<group>'}))
  return id(path)
}
const sourceFiles = ['Shared/Signal.swift','Shared/IslandAttributes.swift']
const products=[]
function target(name,app) {
  const ext = app?'app':'appex'
  const fields = app ?
    '<key>PhoneURL</key><string>'+url.href+'</string><key>NSSupportsLiveActivities</key><true/>'+
    '<key>UILaunchScreen</key><dict/><key>UIApplicationSceneManifest</key><dict><key>UIApplicationSupportsMultipleScenes</key><false/></dict>'+
    '<key>UISupportedInterfaceOrientations</key><array><string>UIInterfaceOrientationPortrait</string></array>' :
    '<key>NSExtension</key><dict><key>NSExtensionPointIdentifier</key><string>com.apple.widgetkit-extension</string></dict>'
  const plist = 'Resources/'+name+'.plist'
  writeFileSync(join(root,plist),'<?xml version="1.0" encoding="UTF-8"?>\n<plist version="1.0"><dict>'+
    '<key>CFBundleName</key><string>$(PRODUCT_NAME)</string><key>CFBundleDisplayName</key><string>Домовой</string>'+
    '<key>CFBundleExecutable</key><string>$(EXECUTABLE_NAME)</string><key>CFBundleIdentifier</key><string>$(PRODUCT_BUNDLE_IDENTIFIER)</string>'+
    '<key>CFBundleVersion</key><string>1</string><key>CFBundleShortVersionString</key><string>1.0</string>'+
    '<key>CFBundleInfoDictionaryVersion</key><string>6.0</string><key>CFBundlePackageType</key><string>'+ (app?'APPL':'XPC!')+
    '</string>'+fields+'</dict></plist>\n')
  ref(plist,'text.plist.xml')
  const sources = [...sourceFiles,...(app?['App/PhoneApp.swift']:['Widget/IslandWidget.swift','Widget/Views.swift'])]
  const productReference = add(name+'product','PBXFileReference',{explicitFileType:app?'wrapper.application':'wrapper.app-extension',
    includeInIndex:0,path:name+'.'+ext,sourceTree:'BUILT_PRODUCTS_DIR'})
  products.push(productReference)
  const build = (path,type)=>add(name+path,'PBXBuildFile',{fileRef:ref(path,type)})
  const phase = (kind,files,extra={})=>add(name+kind,'PBX'+kind+'BuildPhase',{
    buildActionMask:2147483647,files,runOnlyForDeploymentPostprocessing:0,...extra})
  const buildPhases = [phase('Sources',sources.map(s=>build(s,'sourcecode.swift'))),phase('Frameworks',[]),
    phase('Resources',app?[build('Resources/Icons.xcassets','folder.assetcatalog')]:
      ['hero','jump'].map(x=>build('Resources/'+x+'@3x.png','image.png')))]
  const dependencies=[]
  if(app){
    const targetProxy=add('proxy','PBXContainerItemProxy',{containerPortal:id('project'),proxyType:1,
      remoteGlobalIDString:id('Island'),remoteInfo:'Island'})
    dependencies.push(add('dependency','PBXTargetDependency',{target:id('Island'),targetProxy}))
    buildPhases.push(phase('CopyFiles',[add('embed','PBXBuildFile',{fileRef:id('Islandproduct'),
      settings:{ATTRIBUTES:['RemoveHeadersOnCopy']}})],{dstPath:'',dstSubfolderSpec:13,name:'Embed App Extensions'}))
  }
  const settings = {CODE_SIGN_STYLE:'Automatic',GENERATE_INFOPLIST_FILE:'NO',INFOPLIST_FILE:plist,
    PRODUCT_NAME:'$(TARGET_NAME)',PRODUCT_BUNDLE_IDENTIFIER:'local.domovoy.phone.p'+id(url.hostname).slice(0,10)+(app?'':'.island'),
    LD_RUNPATH_SEARCH_PATHS:app?'$(inherited) @executable_path/Frameworks':'$(inherited) @executable_path/Frameworks @executable_path/../../Frameworks',
    ...(app?{ASSETCATALOG_COMPILER_APPICON_NAME:'AppIcon'}:{APPLICATION_EXTENSION_API_ONLY:'YES',SKIP_INSTALL:'YES'})}
  return add(name,'PBXNativeTarget',{buildConfigurationList:config(name,settings),buildPhases,buildRules:[],dependencies,name,
    productName:name,productReference,productType:'com.apple.product-type.'+(app?'application':'app-extension')})
}
const widget = target('Island',false), app = target('Domovoy',true)
const productRefGroup=add('products','PBXGroup',{children:products,name:'Products',sourceTree:'<group>'})
const mainGroup=add('main','PBXGroup',{children:[...mainFiles,productRefGroup],sourceTree:'<group>'})
const rootObject=add('project','PBXProject',{
  buildConfigurationList:config('root',{SDKROOT:'iphoneos',IPHONEOS_DEPLOYMENT_TARGET:'17.0',TARGETED_DEVICE_FAMILY:'1',
    SWIFT_VERSION:'5.0',CLANG_ENABLE_MODULES:'YES',SWIFT_EMIT_LOC_STRINGS:'NO',SUPPORTED_PLATFORMS:'iphoneos iphonesimulator'}),
  compatibilityVersion:'Xcode 14.0',developmentRegion:'ru',hasScannedForEncodings:0,knownRegions:['ru','Base','en'],
  mainGroup,productRefGroup,projectDirPath:'',projectRoot:'',targets:[app,widget]
})
writeFileSync(join(project,'project.pbxproj'),'// !$*UTF8*$!\n'+print({archiveVersion:1,classes:{},objectVersion:56,objects,rootObject})+'\n')
const link='<BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="'+app+'" BuildableName="Domovoy.app" BlueprintName="Domovoy" ReferencedContainer="container:Domovoy.xcodeproj"/>'
writeFileSync(join(project,'xcshareddata/xcschemes/Domovoy.xcscheme'),
  '<?xml version="1.0" encoding="UTF-8"?><Scheme version="1.7">'+
  '<BuildAction parallelizeBuildables="YES" buildImplicitDependencies="YES"><BuildActionEntries>'+
  '<BuildActionEntry buildForTesting="YES" buildForRunning="YES" buildForProfiling="YES" buildForArchiving="YES" buildForAnalyzing="YES">'+link+
  '</BuildActionEntry></BuildActionEntries></BuildAction>'+
  '<LaunchAction buildConfiguration="Debug" selectedDebuggerIdentifier="Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier="Xcode.DebuggerFoundation.Launcher.LLDB" launchStyle="0" useCustomWorkingDirectory="NO" ignoresPersistentStateOnLaunch="NO" allowLocationSimulation="YES">'+
  '<BuildableProductRunnable runnableDebuggingMode="0">'+link+'</BuildableProductRunnable></LaunchAction>'+
  '<ArchiveAction buildConfiguration="Release" revealArchiveInOrganizer="YES"/></Scheme>\n')
console.log(project)
