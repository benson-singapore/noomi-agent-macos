const $ = id => document.getElementById(id)
const avatar = document.querySelector('#portrait video')
const movie = $('movie')
const voice = $('voice')
const reduce = matchMedia('(prefers-reduced-motion: reduce)').matches
const attempt = media => media.play().catch(() => {})
if (!reduce) attempt(avatar)
$('portrait').onclick = () => avatar.paused ? attempt(avatar) : avatar.pause()
function updateSound() {
  const playing = !voice.paused
  $('listen').classList.toggle('on', playing)
  $('listenText').textContent = playing ? '暂停语音' : '听听我的声音'
  document.querySelector('.greeting').textContent = playing ? '周报还没动笔？' : '今天，先做哪件事？'
}
voice.onplay = updateSound
voice.onpause = updateSound
$('listen').onclick = () => {
  movie.pause()
  if (voice.paused) attempt(voice)
  else voice.pause()
}
movie.onplay = () => voice.pause()
const chapters = [
  [4,'桌面聊天','点头像就能开口聊。她思考时会换表情，回答会浮在头像上方。'],
  [8,'语音回复','听她把回复读出来。气泡跟着声音逐句更新，灵动岛也会亮起声波。'],
  [12,'斜杠命令','输入 / 查看可用命令。用 Tab 补全 /focus，再填上分钟数和任务。'],
  [16.8,'番茄钟与灵动岛','头像上显示倒计时，屏幕顶部可以暂停或继续。时间到了，她会提醒你休息。'],
  [32,'快捷聊天与历史记录','按 Control + 空格唤起聊天卡片，点击顶部头像展开历史记录，接着上次的话题聊。此段为界面动效演示。'],
  [38,'快速换装','从形象库里挑一套喜欢的造型，挥手、比心等小动作也会一起换。'],
  [42.6,'自定义网页','给常看的页面设个快捷键。按一下，朋友圈就从头像旁展开。']
]
function playFrom(time) {
  movie.currentTime = time
  movie.muted = false
  attempt(movie)
  movie.scrollIntoView({block:'center',behavior:reduce?'instant':'smooth'})
}
$('watch').onclick = $('full').onclick = () => playFrom(0)
chapters.forEach(([time,title,description]) => {
  const button = document.createElement('button')
  button.innerHTML = '<small>00:'+String(Math.floor(time)).padStart(2,'0')+'</small>'+title+'<span>'+description+'</span>'
  button.onclick = () => playFrom(time)
  $('chapters').append(button)
})
function active(group,index) {
  Array.from($(group).children).forEach((el,i) => el.setAttribute('aria-pressed',String(index === i)))
}
movie.ontimeupdate = () => active('chapters', Math.max(0,chapters.findLastIndex(c=>movie.currentTime>=c[0])))
active('chapters',0)

const face = (style='',yellow=false) => '<img class="'+style+'" alt="Noomi" src="media/'+(yellow?'yellow':'hello')+'.jpg">'
const bubble = text => '<div class="glass">'+text+'</div>'
const topBar = text => '<div class="notch">'+text+'</div>'
const photo = '<img class="mini" src="media/moments.jpg" alt="朋友圈截图">'
const demos = [
  ['快捷聊天','光标在哪里，就在哪里聊','在任意应用中按 Control + 空格唤起 Noomi。点击卡片顶部的头像，就能展开或收起聊天记录。','⌃ 空格　唤起 Noomi','收起卡片', open=>open?
    '<div class="quick"><img src="media/card.png" alt="快捷聊天输入框"><button aria-label="展开聊天记录" aria-expanded="false"><video muted playsinline loop '+(reduce?'':'autoplay')+' poster="media/hello.jpg" src="media/hello.mp4"></video></button></div>':
    '<button class="glass" data-open>⌃ Control + 空格</button>'+face('corner')],
  ['图片问答','把截图发给她','粘贴或拖入图片，配上问题一起发送。每次最多四张，需要支持图片的模型。','发送示例截图','再试一次', sent=>sent?bubble('她在窗边吃面，窗外是上海。')+face():bubble(photo+'这张照片里有什么？　↑')],
  ['媒体查看','点开她发来的照片','收到图片、视频或音频时，头像旁会出现提示。点一下展开查看，朗读会跳过媒体链接。','查看图片','收起图片',open=>open?'<img class="page" src="media/moments.jpg" alt="Noomi 朋友圈图片">':bubble('📷　收到一张照片')+face()],
  ['主动提醒','忙了很久，她会来敲门','久未聊天时，灵动岛会出现一条问候。点击才会朗读，也能设置免打扰时段。','展开提醒','收起提醒',open=>topBar(open?'💧　提醒喝水　🔊':'Noomi　·　有条新消息')+(open?bubble('去倒杯水吧，我在这里等你。'):bubble('点一下灵动岛'))+face()],
  ['番茄钟','先专注一分钟','输入 /focus 1 写周报 开始一分钟专注。试着暂停和继续，感受进度环的变化。','开始专注','暂停',()=>topBar('🍅　写周报　 ·　 <span id="status">就绪</span>')+'<strong id="time">01:00</strong>'+face('active')],
  ['快速换装','今天穿哪一套？','用本地素材创建新形象，或从每日形象里挑选、收藏。片中把快捷键设为了 ⌃B。','换上针织衫','换回西装',yellow=>face('',yellow)+bubble(yellow?'奶黄色针织衫':'黑西装白衬衫')],
  ['心情与动作','她也有自己的小表情','聊天时，头像会跟随状态切换表情。空闲时她也会做小动作。','戳一戳','再戳一下',happy=>bubble(happy?'😆　开心':'👀　听你说')+'<video muted playsinline loop '+(reduce?'':'autoplay')+' poster="media/hello.jpg" src="media/hello.mp4" aria-label="挥手动作"></video>'],
  ['网页面板','朋友圈就在手边','为网页设置独立快捷键，面板可以拖动和调整大小。这里用片中的 ⌃N 展示朋友圈。','打开朋友圈','收起朋友圈',open=>(open?'<img class="page" src="media/moments.jpg" alt="Noomi 的午餐动态">':bubble('⌃ N　朋友圈'))+face('corner',true)],
  ['桌面布局','给工作多留一点空间','在头像上按 ⌘+ 或 ⌘− 调整大小，也可以拖到桌面角落。','缩小头像','恢复大小',small=>face(small?'tiny corner':'')+bubble(small?'⌘−':'⌘0　实际大小')],
  ['配置迁移','换台 Mac，继续聊','导出加密的 .noomi 文件，在新电脑上用密码恢复设置。聊天记录可按需带走。此处仅演示流程。','模拟导出','返回',done=>done?bubble('🔒　Noomi.noomi')+bubble('新 Mac　·　输入密码导入'):bubble('模型配置　✓　语音　✓')+bubble('形象设置　✓　聊天记录　可选')]
]
let interval
function showDemo(i) {
  clearInterval(interval)
  active('choices',i)
  const [label,title,detail,start,stop,draw] = demos[i]
  $('name').textContent=title
  $('detail').textContent=detail
  const action=$('action')
  action.textContent=start
  let open=false
  $('stage').innerHTML=draw(false)
  if(i===0){
    const toggleCard=()=>{
      open=!open
      action.textContent=open?stop:start
      $('stage').innerHTML=draw(open)
      if(!open){
        $('stage').querySelector('[data-open]').onclick=toggleCard
        action.focus({preventScroll:true})
        return
      }
      const card=$('stage').querySelector('.quick')
      const button=card.querySelector('button')
      button.focus({preventScroll:true})
      button.onclick=()=>{
        const expanded=card.classList.toggle('expanded')
        const image=card.querySelector('img')
        image.src=expanded?'media/history.png':'media/card.png'
        image.alt=expanded?'写周报的番茄钟聊天记录':'快捷聊天输入框'
        button.setAttribute('aria-expanded',String(expanded))
        button.setAttribute('aria-label',expanded?'收起聊天记录':'展开聊天记录')
      }
    }
    action.onclick=toggleCard
    $('stage').querySelector('[data-open]').onclick=toggleCard
    return
  }
  if(label!=='番茄钟'){
    action.onclick=()=>{
      open=!open
      $('stage').innerHTML=draw(open)
      action.textContent=open?stop:start
    }
    return
  }
  let left=60000
  let end
  function tick(){
    left=Math.max(0,end-Date.now())
    const seconds=Math.ceil(left/1000)
    $('time').textContent=seconds===60?'01:00':'00:'+String(seconds).padStart(2,'0')
    $('stage').querySelector('img').style.background='conic-gradient(#ff355e '+left/600+'%, #fff 0)'
    if(!left){
      clearInterval(interval)
      open=false
      $('status').textContent='该休息了'
      action.textContent='再来一分钟'
    }
  }
  action.onclick=()=>{
    if(open){
      clearInterval(interval)
      tick()
      if(!left)return
      open=false
      action.textContent='继续'
      $('status').textContent='已暂停'
    }else{
      open=true
      end=Date.now()+(left||60000)
      $('status').textContent='专注中'
      action.textContent=stop
      tick()
      interval=setInterval(tick,250)
    }
  }
}
demos.forEach(([text],i)=>{
  const button=document.createElement('button')
  button.textContent=text
  button.onclick=()=>showDemo(i)
  $('choices').append(button)
})
showDemo(0)
