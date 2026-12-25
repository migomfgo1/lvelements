
'use strict';

// The bundled Swift catalog is the source of truth. Only unsaved UI state lives here.
const kinds = ['Crystals', 'Metals', 'Minerals', 'Substances'];
const singular = ['Crystal', 'Metal', 'Mineral', 'Substance'];
const categories = ['#39d8ff','#7582ff','#ff9827','#ff385f'];
const metrics = [
  { key:'strength', label:'Strength', color:'#159fff', icon:'shield' },
  { key:'energy', label:'Energy', color:'#ba67ff', icon:'bolt' },
  { key:'risk', label:'Risk', color:'#ff9c26', icon:'risk' }
];
const colors = ['36ee96','b580ff','79a5ff','88daff','ffac41','ff4666','13deef','c073ff','fd91d3',
  'f59363','4f88ff','8fa6d0','abe4ff','ff632b','24c8ed','b9f855','ffdd63','c48cff'];
const sections = ['Catalog','Collection','Analytics','Profile'];
const themes = ['System','Dark','Light'];
const $ = (selector, root=document) => root.querySelector(selector);
const page = $('#page'), tabs = $('#tabs'), overlay = $('#overlay'), shell = $('#shell');
const motion = matchMedia('(prefers-reduced-motion: reduce)');
const escape = text => String(text ?? '').replace(/[&<>"']/g, c =>
  ({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
const tint = index => '#' + colors[index];
const label = item => item.symbol.trim() || Array.from(item.name).slice(0,2).map((c,i) =>
  i ? c.toLowerCase() : c.toUpperCase()).join('');
const category = item => singular[kinds.indexOf(item.kind)];
const call = (command, data={}) => window.webkit.messageHandlers.elementAtlas.postMessage({command,...data});
let library = [], journal, all = [], favorites = [], readOnly = false;
let current = 0, hero = 0, own = false, source = 0, chosen = -1, measure = 0;
let editor, compared, identity, busy = false, dismissAction, noticeTimer;
const paths = sections.map(() => ({scroll:0, card:null, filter:-1, search:false, text:'', chipScroll:0}));
const route = () => paths[current];
const byId = id => all.find(item => item.id === id);
const isSaved = id => journal.bookmarks.includes(id);

const shapes = {
  grid:'<rect x="2" y="2" width="9" height="9" rx="2"/><rect x="13" y="2" width="9" height="9" rx="2"/><rect x="2" y="13" width="9" height="9" rx="2"/><rect x="13" y="13" width="9" height="9" rx="2"/>',
  bookmark:'<path d="M5 21V4a2 2 0 0 1 2-2h10a2 2 0 0 1 2 2v17l-7-5-7 5Z"/>',
  chart:'<rect x="1" y="10" width="6" height="12" rx="1.7"/><rect x="9" y="6" width="6" height="16" rx="1.7"/><rect x="17" y="2" width="6" height="20" rx="1.7"/>',
  person:'<path fill-rule="evenodd" d="M12 1a11 11 0 1 0 .01 0M12 5a3.7 3.7 0 1 1-.01 0M5.2 18c.6-5.7 13-5.7 13.6 0a9.1 9.1 0 0 1-13.6 0"/>',
  plus:'<path d="M12 3v18M3 12h18"/>',
  search:'<circle cx="10" cy="10" r="7"/><path d="m15 15 6 6"/>',
  close:'<path d="m5 5 14 14m0-14L5 19"/>',
  compare:'<path d="M21 7H3l5-5m-5 15h18l-5 5"/>',
  back:'<path d="M15 4 7 12l8 8"/>',
  next:'<path d="m9 5 7 7-7 7"/>',
  edit:'<path d="m4 15 12-12a2.1 2.1 0 0 1 3 0l2 2a2.1 2.1 0 0 1 0 3L9 20l-7 2Z M14 5l5 5"/>',
  zoom:'<path d="M3 10V3h7M3 3l7 7m11 4v7h-7m7 0-7-7"/>',
  shrink:'<path d="M10 3v7H3m0-7 7 7m4 11v-7h7m0 7-7-7"/>',
  stars:'<path d="M13 4c1.2 7.5 2 8.5 8.8 9.5C15 14.8 14 16 13 23c-1-7-2-8.2-9-9.5C11 12.5 12 11 13 4M5 0l1 4 4 1-4 1-1 4-1-4-4-1 4-1Z"/>',
  globe:'<circle cx="12" cy="12" r="10"/><ellipse cx="12" cy="12" rx="4" ry="10"/><path d="M2 12h20"/>',
  people:'<circle cx="8" cy="7" r="4"/><circle cx="17.5" cy="8" r="3.3"/><path d="M0 21q0-16 16 0M12 14q10-6 12 7h-6q-1-5-6-7"/>',
  shield:'<path d="M12 1 3 5v6q0 7 9 12 9-5 9-12V5Z"/>',
  risk:'<path fill-rule="evenodd" d="M10 3q2-3 4 0l9 15q2 4-2 4H3q-4 0-2-4ZM11 8v7h2V8Zm0 9v2h2v-2Z"/>',
  bolt:'<path d="M14 0 3 14h7L8 24l13-15h-9Z"/>',
  lock:'<rect x="4" y="10" width="16" height="11" rx="3"/><path d="M7 10V7a5 5 0 0 1 10 0v3M12 14v3"/>',
  info:'<circle cx="12" cy="12" r="10"/><path d="M11 11h1v6m-2 0h4m-2-10v.25"/>',
  photo:'<rect x="1" y="3" width="22" height="18" rx="3"/><circle cx="8" cy="9" r="2"/><path d="m2 18 5-4 3 3 6-7 7 7"/>',
  theme:'<circle cx="12" cy="12" r="10"/><path fill="currentColor" d="M12 2v20a10 10 0 0 0 0-20Z"/>',
  touch:'<path d="M6 17 2 12m0 6 2 3M8 16V4a2 2 0 0 1 4 0v8-4q3-2 4 2 3-1 3 2 3-1 3 3l-2 7h-8l-7-8q-1-4 3-1"/>',
  check:'<path d="m4 12 5 5L20 6"/>',
  choose:'<path d="m7 8 5-5 5 5m-10 8 5 5 5-5"/>'
};
function icon(name, fill=false) {
  return `<svg class="icon" aria-hidden="true" viewBox="0 0 24 24" fill="${fill?'currentColor':'none'}" stroke="${fill?'none':'currentColor'}" stroke-width="1.9" stroke-linecap="round" stroke-linejoin="round">${shapes[name]}</svg>`;
}
function action(key, text, glyph, additional='') {
  return `<button type="button" class="action" data-action="${key}" aria-label="${text}" ${additional}>${icon(glyph)}</button>`;
}
function notify(text) {
  const box = $('#notice');
  box.textContent = text;
  box.hidden = false;
  clearTimeout(noticeTimer);
  noticeTimer = setTimeout(()=>box.hidden=true, 4400);
}
async function commit(command, data) {
  const result = await call(command,data);
  if (result.library) library = result.library;
  journal = result.journal;
  all = journal.custom.concat(library);
  favorites = all.filter(item => isSaved(item.id));
  readOnly = result.readOnly;
  document.documentElement.dataset.theme = ['system','dark','light'][themes.indexOf(journal.theme)];
  if (result.warning) {
    notify(result.warning);
    if (!['reload','open'].includes(command)) return null;
  }
  return result;
}


const observedImages = new IntersectionObserver(entries => {
  for (const entry of entries) {
    if (!entry.isIntersecting) continue;
    const image = entry.target;
    observedImages.unobserve(image);
    call('photo', {id:image.dataset.photo, small:image.dataset.small==='true'}).then(data => {
      if (!image.isConnected) return;
      if (data) image.src = 'data:image/jpeg;base64,' + data;
      else image.alt = 'Photo unavailable';
    }).catch(()=>notify('Could not open this photo.'));
  }
}, {rootMargin:'180px'});
function loadPhotos(root=document) {
  root.querySelectorAll('img[data-photo]:not([src])').forEach(image=>observedImages.observe(image));
}
function gem(index) {
  const x = [4,422,840][index%3]/848*100;
  const y = [4,417,832][Math.floor(index%9/3)]/848*100;
  return `<span class="gem ${index>8?'atlas-b':''}" style="background-position:${x}% ${y}%" aria-hidden="true"></span>`;
}
function sky(rings=false) {
  return `<span class="stars" aria-hidden="true"></span>${rings?'<span class="orbits" aria-hidden="true"></span>':''}`;
}
function art(item, large=false, preview='') {
  const photo = preview ? `<img alt="" src="${preview}">` : item.photo ?
    `<img data-photo="${escape(item.id)}" data-small="${!large}" alt="">` : gem(item.artwork);
  return `<span class="art${large?' large':''}" style="--tint:${tint(item.artwork)}">${sky(large)}${photo}</span>`;
}
function bookmark(item) {
  const active = isSaved(item.id);
  return `<button type="button" class="bookmark" data-action="bookmark" data-id="${item.id}"
    aria-label="${active?'Remove from favorites':'Add to favorites'}, ${escape(item.name)}"
    aria-pressed="${active}">${icon('bookmark',active)}</button>`;
}
function tile(item) {
  return `<article class="tile" style="--tint:${tint(item.artwork)}">
    <button class="open-tile" data-action="card" data-id="${item.id}">
      ${art(item)}<span class="symbol">${escape(label(item))}</span>
      <span class="caption"><strong>${escape(item.name)}</strong><span>${escape(item.source || category(item))}</span></span>
    </button>${bookmark(item)}</article>`;
}
function featured() {
  return `<section class="featured" aria-label="Spotlight">${[0,10,17].map((number,i)=>{
    const item = byId('sample-'+number);
    return `<button class="hero" data-action="card" data-id="${item.id}" style="--tint:${tint(number)}">
      ${sky(true)}${gem(number)}
      <span class="intro">${icon('stars',true)}SPOTLIGHT</span>
      <span class="hero-name">${item.name}</span><span class="universe">${item.source}</span>
      <span class="dots" aria-hidden="true">${[0,1,2].map(n=>`<i class="${i===n?'selected':''}"></i>`).join('')}</span>
    </button>`;
  }).join('')}</section>`;
}
function bar(title, controls='') {
  return `<header><h1>${title}</h1>${controls?`<div class="tools">${controls}</div>`:''}</header>`;
}
function segmented(action, names, active) {
  return `<div class="segmented" style="--selected:${active};--count:${names.length}">${names.map((name,i)=>
    `<button data-action="${action}" data-value="${i}" aria-pressed="${active===i}">${name}</button>`).join('')}</div>`;
}
function empty(glyph, headline, text, create=false) {
  return `<section class="empty">${icon(glyph)}<h2>${headline}</h2><p>${text}</p>${create?'<button data-action="create" class="primary">Create an element</button>':''}</section>`;
}
function catalogResults() {
  const {filter,text} = route();
  const data = current ? (own ? journal.custom : favorites) : all;
  const normalize = value => value.trim().toLowerCase().normalize('NFD').replace(/[\u0300-\u036f]/g,'');
  const query = normalize(text);
  const items = data.filter(item => (filter<0 || item.kind===kinds[filter]) && (!query ||
    [item.name,label(item),item.source,item.origin,item.recipient,item.story,category(item),item.kind].some(value=>normalize(value).includes(query))));
  if (items.length) return `<div class="tiles">${items.map(tile).join('')}</div>`;
  if (query) return empty('search','No results','Try a different name, world or property.');
  return own ? empty('plus','No creations yet','Invent a material and describe its properties.',true) :
    empty('bookmark','Your favorites will appear here','Tap the bookmark on an element to save it here.');
}
function catalog() {
  const {search,text,filter} = route();
  const tools = action('search',search?'Close search':'Search',search?'close':'search')+action('create','Add element','plus');
  return `${bar(current?'Collection':escape(document.title),tools)}
    ${search?`<label class="query">${icon('search')}<input type="search" id="query" placeholder="Name, world or property" aria-label="Search elements" autocomplete="off" autocorrect="off" value="${escape(text)}"></label>`:''}
    ${current?segmented('collection',['Favorites · '+favorites.length,'Mine · '+journal.custom.length],+own):
    `${!search && filter===-1?featured():''}
      <div class="filters">${['All',...kinds].map((name,i)=>`<button data-action="filter" data-value="${i-1}" aria-pressed="${i-1===filter}"><span>${name}</span></button>`).join('')}</div>`}
    <section id="results">${catalogResults()}</section>`;
}
function track(value, color) {
  return `<span class="track"><i style="width:${value}%;background:${color}"></i></span>`;
}
function detail(item) {
  const info = (title, text, name) => text.trim()?`<div class="info">${icon(name,name==='people')}
    <div><small>${title}</small><div class="copy">${escape(text.trim())}</div></div></div>`:'';
  const details = info('Origin',item.origin,'globe')+info('Who it affects',item.recipient,'people');
  return `<header class="card-header">
    <div class="tools">${action('back','Back','back')}</div>
    <strong>${escape(label(item))}</strong>
    <div class="tools">${!item.builtIn?action('edit','Edit','edit'):''}${bookmark(item)}</div>
  </header>
  <div class="detail">
    <button class="scene" data-action="inspect" aria-label="Enlarge image" aria-expanded="false">
      ${art(item,true)}<span class="expand">${icon('zoom')}</span>
    </button>
    <section class="copy story">
      <strong>${[category(item),escape(item.source)].filter(Boolean).join('  ·  ')}</strong>
      <h1>${escape(item.name)}</h1>${item.story.trim()?`<p>${escape(item.story.trim())}</p>`:''}
    </section>
    ${details?`<section class="panel">${details}</section>`:''}
    <section class="panel">
      <div class="between"><h2>Properties</h2><button class="link" data-action="compare">Compare</button></div>
      ${metrics.map(m=>`<div class="rating">
        <div class="line"><i style="color:${m.color}">${icon(m.icon,true)}</i>${m.label}<b>${item[m.key]}</b><span>/ 100</span></div>
        ${track(item[m.key],m.color)}</div>`).join('')}
      <p class="footnote">These fictional ratings use a scale of 0 to 100.</p>
    </section>
    ${!item.builtIn?'<button class="danger full" data-action="delete">Delete element</button>':''}
  </div>`;
}


function analyticsData() {
  const data = [all,favorites,journal.custom][source];
  const counts = kinds.map(kind => data.filter(item=>item.kind===kind).length);
  if (!counts[chosen]) chosen = -1;
  const filtered = data.filter(item=>chosen<0 || item.kind===kinds[chosen]);
  return {data,counts,filtered};
}
function distribution(data,counts,filtered) {
  let offset = 0;
  const arcs = counts.map((count,i) => {
    if (!count) return '';
    const span = count/data.length*2*Math.PI;
    const inset = Math.min(0.18,span*0.20);
    const start = offset + inset, end = offset+span-inset;
    offset += span;
    const at = v=>`${84+69*Math.sin(v)} ${84-69*Math.cos(v)}`;
    return `<path class="${chosen===i?'highlight':''}" stroke="${categories[i]}" stroke-width="21" stroke-linecap="round"
      opacity="${chosen<0||chosen===i?1:0.23}" data-action="slice" data-value="${i}"
      d="M${at(start)} A69 69 0 ${end-start>Math.PI?1:0} 1 ${at(end)}"/>`;
  }).join('');
  return `<section class="panel distribution">
    <div class="between"><h2>Categories</h2>${chosen<0?'':'<button class="link" data-action="slice" data-value="-1">Clear</button>'}</div>
    <div class="stats"><div class="ring">
      <svg viewBox="0 0 168 168" fill="none" aria-hidden="true">${arcs}</svg>
      <span aria-live="polite"><b>${filtered.length}</b>${chosen<0?'Total':'Selected'}</span>
    </div><div class="legend">
      ${counts.map((n,i)=>n?`<button data-action="slice" data-value="${i}" aria-pressed="${chosen===i}">
      <i style="background:${categories[i]}"></i>${kinds[i]}<strong>${n}</strong></button>`:'').join('')}
    </div></div></section>`;
}
function analytics() {
  const {data,counts,filtered} = analyticsData();
  const field = metrics[measure].key;
  const ranking = filtered.slice().sort((a,b)=>b[field]-a[field]).slice(0,5);
  const title = bar('Analytics',action('compare','Compare','compare'))+segmented('source',['All','Favorites','Mine'],source);
  if (!data.length) return title + (source===1 ?
    empty('chart','No favorites yet','Bookmark an element in the catalog to see its stats.') :
    empty('plus','No creations yet','Add your first element to the collection.',true));
  return `${title}${distribution(data,counts,filtered)}
    <section class="panel ranking">
      <h2>Top elements</h2>${segmented('metric',metrics.map(m=>m.label),measure)}
      ${ranking.map(item=>`<button class="rank" data-action="card" data-id="${item.id}">
        ${art(item)}<span><span class="between">${escape(item.name)}<b>${item[field]}</b></span>
        ${track(item[field],categories[kinds.indexOf(item.kind)])}</span></button>`).join('')}
      <p class="footnote">The top five scores on a scale of 0 to 100. Tap a row to explore an element.</p>
    </section>
    <button class="compare full" data-action="compare">${icon('compare')}Compare two elements</button>`;
}
function options(list, selected, labels=list) {
  return list.map((value,i)=>`<option value="${escape(value)}"${value===selected?' selected':''}>${escape(labels[i])}</option>`).join('');
}
function comparison() {
  const [a,b] = compared.map(byId);
  const choice = (item,index) => {
    const choices = all.filter(x => x.id!==compared[1-index]);
    return `<label class="choice">${art(item)}
      <strong>${escape(item.name)} ${icon('choose')}</strong><small>${escape(item.source||category(item))}</small>
      <select aria-label="${index?'Second':'First'} element" data-compare="${index}">
        ${options(choices.map(i=>i.id),item.id,choices.map(i=>i.name))}
      </select></label>`;
  };
  return `<div class="duo">${choice(a,0)}${choice(b,1)}</div>
  <section class="panel">${metrics.map(({label,key})=>`<div class="versus">
    <strong class="between"><span>${a[key]}</span>${label}<span>${b[key]}</span></strong>
    <div>${track(a[key],'var(--accent)')}${track(b[key],'var(--purple)')}</div>
  </div>`).join('')}</section>
  <section class="panel"><h3>Score differences</h3>${metrics.map(m=>{
    const d = a[m.key]-b[m.key];
    return `<div class="line delta"><i style="color:${m.color}">${icon(m.icon,true)}</i>${m.label}
      <b>${!d?'Tie':escape((d>0?a:b).name)+' +'+Math.abs(d)}</b></div>`;
  }).join('')}</section>
  <p class="footnote">Ratings range from 0 to 100. Tap either name to choose another element.</p>`;
}

function profile() {
  const row = (key,title,glyph) => `<button class="row" data-action="${key}">${icon(glyph)}${title}${icon('next')}</button>`;
  return `${bar('Profile')}
    <section class="panel account">
      <button data-action="identity">
        <span class="avatar">${art({artwork:journal.avatar},true)}</span>
        <h2>${escape(journal.alias)}</h2><span>Edit profile</span>
      </button>
      <div class="counts"><button data-action="my"><b>${journal.custom.length}</b>My elements</button>
        <button data-action="saved"><b>${favorites.length}</b>Favorites</button></div>
    </section>
    <h3 class="section-title">Settings</h3>
    <section class="panel rows">
      <label class="row">${icon('theme')}Appearance<select id="theme" aria-label="Appearance">${options(themes,journal.theme)}</select>${icon('choose')}</label>
      <button class="row" data-action="haptics" role="switch" aria-checked="${journal.haptics}">${icon('touch')}Haptic feedback<span class="toggle"></span></button>
    </section>
    <h3 class="section-title">Data</h3>
    <section class="panel rows">${row('privacy','Privacy','lock')}${row('about','About','info')}
      ${readOnly?row('reload','Reload data','back'):''}
      <button class="row danger" data-action="erase">Delete my data</button>
    </section><p class="version">LV Elements · 1.0</p>`;
}

const information = {
  privacy: [
    ['Data collection','LV Elements works offline without an account. The developer collects no data. There are no ads, trackers, third-party analytics or cloud sync.'],
    ['Storage','Your display name, settings, favorites and elements stay on this device. The app excludes its data folder from iOS backups. It calculates charts locally and keeps no browsing or search history.'],
    ['Photos','The system picker shares only the photo you select. To work offline, choose a photo already on this device. The app saves a smaller copy without the original metadata. Your original stays in Photos.'],
    ['Deleting data','You can remove a photo or delete an element from its card. To clear your collection, open Profile and tap Delete my data. The app cannot restore your collection after you delete the app.']
  ],
  about: [
    ['LV Elements','A pocket atlas of fictional materials from books, myths, films and comics. The Crimson Isles, the Night Sea and Nera Orbit are worlds created for this atlas.'],
    ['Reading a card','Each material has a short symbol. Ratings from 0 to 100 represent strength, energy and risk. These scores are creative interpretations.'],
    ['Sources','The atlas draws on DC and Marvel stories, J.R.R. Tolkien’s The Lord of the Rings, Frank Herbert’s Dune, Kurt Vonnegut’s Cat’s Cradle, Star Wars and Plato’s Critias.'],
    ['Artwork','This independent project uses the names of works and materials for reference. Its illustrations were created specifically for the catalog with a generative model.']
  ]
};
function gallery(selection, avatar=false) {
  return `<div class="gallery ${avatar?'portraits':''}">${colors.map((_,i)=>
    `<button data-action="${avatar?'avatar':'illustration'}" aria-pressed="${selection===i}" data-value="${i}" aria-label="${avatar?'Avatar':'Illustration'} ${i+1}">${gem(i)}</button>`).join('')}</div>`;
}
function photoPanel() {
  const {sample, preview} = editor;
  const hasPhoto = preview || sample.photo;
  return `<div class="preview">${art(sample,true,preview)}</div>
    <div class="photo-tools"><button class="link" data-action="pick">${icon('photo')}${hasPhoto?'Change photo':'Choose photo'}</button>
    ${hasPhoto?'<button class="danger" data-action="clearPhoto">Remove</button>':''}</div>
    ${hasPhoto?'':gallery(sample.artwork)}`;
}
function fields() {
  const {sample} = editor;
  const field = (key,label,max,extra='') => `<input name="${key}" aria-label="${label}" placeholder="${label}" maxlength="${max}" autocomplete="off" value="${escape(sample[key])}" ${extra}>`;
  return `<div id="photo">${photoPanel()}</div>
    <h3 class="section-title">Element</h3>
    <section class="panel rows">${field('name','Name',60)}${field('symbol','Symbol, e.g. Kt',3,'autocorrect="off"')}
      <label class="row">Category<select name="kind" aria-label="Category">${options(kinds,sample.kind,singular)}</select>${icon('choose')}</label>
    </section>
    <h3 class="section-title">Story</h3>
    <section class="panel rows">${field('source','World or source',300)}${field('origin','Where it comes from',600)}
      ${field('recipient','Who uses it or feels its effects',600)}
      <textarea name="story" rows="4" placeholder="Description and uses" aria-label="Description and uses">${escape(sample.story)}</textarea>
    </section>
    <h3 class="section-title">Properties</h3>
    <section class="panel rows">${metrics.map(m=>`<label class="slider" style="--color:${m.color}">
      <span class="line"><i>${icon(m.icon,true)}</i>${m.label}<output>${sample[m.key]}</output></span>
      <input type="range" min="0" max="100" step="1" name="${m.key}" aria-label="${m.label}" value="${sample[m.key]}"></label>`).join('')}</section>
    <p class="footnote">Rate each property from 0 to 100 to compare your creation with other elements.</p>`;
}


function remember() {
  const pos = route();
  if (pos.card) return;
  pos.scroll = page.scrollTop;
  const featured = $('.featured');
  if (featured?.clientWidth) hero = Math.round(featured.scrollLeft/featured.clientWidth);
  if ($('.filters')) pos.chipScroll = $('.filters').scrollLeft;
}
function draw(transition='', box=null) {
  observedImages.disconnect();
  const pos = route();
  const item = byId(pos.card);
  if (!item) pos.card = null;
  page.innerHTML = `<div class="content${item?' narrow':''}">${item ? detail(item) :
    current===3?profile():current===2?analytics():catalog()}</div>`;
  tabs.innerHTML = sections.map((title,i)=>`<button data-action="tab" data-value="${i}" aria-current="${current===i?'page':'false'}">
    ${icon(['grid','bookmark','chart','person'][i],true)}<span>${title}</span></button>`).join('');
  tabs.style.setProperty('--tab',current);
  const feature = $('.featured');
  if (feature) feature.scrollLeft = feature.clientWidth * hero;
  if ($('.filters')) $('.filters').scrollLeft = pos.chipScroll;
  page.scrollTop = item ? (pos.detailScroll || 0) : pos.scroll;
  loadPhotos(page);
  if (!transition || motion.matches) return;
  const content = $('.content');
  if (transition==='open' && box) {
    const scene = $('.scene'), target = scene.getBoundingClientRect();
    const x = box.left-target.left + (box.width-target.width)/2;
    const y = box.top-target.top + (box.height-target.height)/2;
    scene.animate([{transform:`translate(${x}px,${y}px) scale(${Math.max(.24,box.width/target.width)})`,opacity:.5},
      {transform:'none',opacity:1}],{duration:380,easing:'cubic-bezier(.18,.84,.29,1)'});
  }
  const moving = transition==='graph'?$('.ranking'):transition==='open'?$('.story'):content;
  moving?.animate([{opacity:.48,transform:transition==='back'?'translateX(-22px)':'translateY(9px)'},
    {opacity:1,transform:'none'}],{duration:240,easing:'ease-out'});
}
let lastFocus;
function lockBackground(root, locked) {
  root.inert = locked;
  if (locked) root.setAttribute('aria-hidden','true');
  else root.removeAttribute('aria-hidden');
}
function sheet(title, body, save='') {
  lastFocus = document.activeElement;
  overlay.hidden = false;
  overlay.innerHTML = `<section class="sheet" role="dialog" aria-modal="true" aria-label="${title}">
    <div class="sheet-head">${save?'<button data-action="close">Cancel</button>':'<span></span>'}
      <strong>${title}</strong><button id="commit" data-action="${save||'close'}">Done</button>
    </div><div class="sheet-body">${body}</div></section>`;
  lockBackground(shell,true);
  loadPhotos(overlay);
  if (save) updateCommit();
}
function dismiss() {
  if (editor) call('discardPhoto').catch(()=>{});
  identity = editor = compared = null;
  overlay.hidden = true;
  overlay.replaceChildren();
  lockBackground(shell,false);
  lastFocus?.focus({preventScroll:true});
}
function confirmAction(title, confirmLabel, proceed, text='') {
  dismissAction = proceed;
  const modal = $('#confirm');
  modal.innerHTML = `<section role="alertdialog" aria-modal="true" aria-labelledby="question">
    <strong id="question">${escape(title)}</strong>${text?`<p>${escape(text)}</p>`:''}
    <button class="danger" data-action="proceed">${confirmLabel}</button>
    <button data-action="cancel">Cancel</button></section>`;
  modal.hidden = false;
  lockBackground(overlay.hidden?shell:overlay,true);
}
function cancelConfirm() {
  $('#confirm').hidden = true;
  $('#confirm').replaceChildren();
  lockBackground(overlay.hidden?shell:overlay,false);
  dismissAction = null;
}
function startEditor(item) {
  const sample = item?{...item}:{
    id:'',name:'',symbol:'',source:'',origin:'',recipient:'',story:'',kind:kinds[0],
    strength:50,energy:50,risk:50,artwork:0,builtIn:false
  };
  editor = {sample, baseline:JSON.stringify(sample),preview:''};
  sheet(item?'Edit element':'New element',fields(),'save');
}
function changed() {
  return editor && (editor.preview || JSON.stringify(editor.sample)!==editor.baseline);
}
function updateCommit() {
  if (editor) $('#commit').disabled = !editor.sample.name.trim() || !changed();
  if (identity) $('#commit').disabled = !identity.alias.trim();
}
function redrawPhoto() {
  const oldScroll = $('#photo .gallery')?.scrollLeft || 0;
  $('#photo').innerHTML = photoPanel();
  const gallery = $('#photo .gallery');
  if (gallery) gallery.scrollLeft = oldScroll;
  loadPhotos(overlay);
}
function switchTab(index, group) {
  if (route().card) route().detailScroll = page.scrollTop;
  else remember();
  if (current===index || group!==undefined) {
    Object.assign(paths[index],{card:null,scroll:0});
    if (group!==undefined) Object.assign(paths[index],{search:false,text:''});
  }
  current = index;
  if (group!==undefined) own = group;
  draw('tab');
}
async function handle(button) {
  const {action,id,value} = button.dataset;
  const pos = route();
  const item = byId(pos.card);
  const index = Number(value);
  switch(action) {
    case 'tab': switchTab(index); break;
    case 'saved': case 'my': switchTab(1,action==='my'); break;
    case 'search':
      remember();
      pos.search = !pos.search;
      pos.text = ''; pos.scroll = 0;
      draw('search'); $('#query')?.focus(); break;
    case 'filter':
      remember();
      pos.filter=index; pos.scroll=0;
      draw('filter');
      $(`[data-action="filter"][data-value="${index}"]`)?.scrollIntoView({block:'nearest',inline:'nearest'});
      break;
    case 'collection': own=!!index; pos.scroll=0; draw('filter'); break;
    case 'card':
      remember();
      pos.card=id; pos.detailScroll=0;
      draw('open',button.getBoundingClientRect()); break;
    case 'back': pos.card=null; draw('back'); break;
    case 'inspect': {
      const expand = button.getAttribute('aria-expanded')!=='true';
      button.setAttribute('aria-expanded',String(expand));
      button.setAttribute('aria-label',expand?'Reduce image':'Enlarge image');
      $('.expand',button).innerHTML = icon(expand?'shrink':'zoom'); break;
    }
    case 'bookmark': {
      if (!await commit('bookmark',{id})) break;
      if (current===1 && !own && !item) { remember(); draw(); break; }
      const updated = byId(id);
      button.outerHTML = bookmark(updated);
      const active = $(`.bookmark[data-id="${id}"]`);
      if (active && !motion.matches) active.animate([{transform:'scale(.72)'},{transform:'scale(1.23)'},{transform:'scale(1)'}],{duration:310});
      if (current===1 && !item) $('.segmented button').textContent = 'Favorites · '+favorites.length;
      break;
    }
    case 'source': source=index; chosen=-1; pos.scroll=0; draw('graph'); break;
    case 'metric': case 'slice':
      remember();
      if (action==='metric') measure=index;
      else chosen=chosen===index?-1:index;
      draw('graph'); break;
    case 'compare': {
      const first = item?.id || analyticsData().filtered[0]?.id || 'sample-0';
      compared = [first,first==='sample-0'?'sample-1':'sample-0'];
      sheet('Compare',comparison()); break;
    }
    case 'create': remember(); startEditor(null); break;
    case 'edit': pos.detailScroll=page.scrollTop; startEditor(item); break;
    case 'pick': {
      button.disabled=true;
      try {
        const image = await call('choosePhoto');
        if (image && editor) {
          editor.preview='data:image/jpeg;base64,'+image;
          redrawPhoto(); updateCommit();
        }
      } finally { button.disabled=false; }
      break;
    }
    case 'clearPhoto':
      await call('discardPhoto');
      editor.preview=''; editor.sample.photo=null;
      redrawPhoto(); updateCommit(); break;
    case 'illustration':
      editor.sample.artwork=index; redrawPhoto(); updateCommit(); break;
    case 'save': {
      const {sample,preview} = editor;
      if (!sample.name.trim()) break;
      const result = await commit('save',{sample,newPhoto:!!preview,keepPhoto:!!sample.photo && !preview});
      if (!result) break;
      dismiss();
      if (!sample.id) {
        if (current===2) current=1;
        own=true;
        Object.assign(route(), {filter:-1,search:false,text:'',scroll:0,detailScroll:0,chipScroll:0});
      }
      route().card = result.saved;
      draw('saved'); break;
    }
    case 'delete':
      confirmAction(`Delete “${item.name}” and its local photo?`,'Delete',async ()=>{
        if (!await commit('delete',{id:item.id})) return;
        for (const p of paths) if (p.card===item.id) p.card=null;
        draw('back');
      }); break;
    case 'identity':
      identity={alias:journal.alias,avatar:journal.avatar};
      sheet('Profile',`<h3 class="section-title">Name on this device</h3>
        <section class="panel rows"><input name="alias" aria-label="Display name" placeholder="Display name" maxlength="30" value="${escape(identity.alias)}"></section>
        <h3 class="section-title">Avatar</h3>${gallery(identity.avatar,true)}`,'applyProfile'); break;
    case 'avatar':
      identity.avatar=index;
      $('.portraits').outerHTML=gallery(index,true); break;
    case 'applyProfile':
      if (await commit('profile',identity)) { dismiss(); draw(); } break;
    case 'haptics':
      if (await commit('haptics')) button.setAttribute('aria-checked',String(journal.haptics)); break;
    case 'reload': await commit('reload'); draw(); break;
    case 'about': case 'privacy':
      sheet(action==='privacy'?'Privacy':'About',information[action].map(([title,text])=>
        `<h3 class="section-title">${title}</h3><section class="panel copy">${text}</section>`).join('')); break;
    case 'erase':
      confirmAction('Delete your elements, their photos, favorites and settings?','Continue',()=>{
        confirmAction('Permanently delete your data?','Delete',async ()=>{
          if (!await commit('reset')) return;
          for (const p of paths) Object.assign(p,{card:null,scroll:0,filter:-1,text:'',search:false,chipScroll:0});
          source=measure=hero=0; own=false; chosen=-1;
          draw(); notify('Your data has been deleted.');
        },'The built-in catalog and the originals in Photos will stay on your device.');
      }); break;
    case 'close':
      if (changed()) confirmAction('Discard changes?','Discard',dismiss);
      else dismiss();
      break;
    case 'cancel': cancelConfirm(); break;
    case 'proceed': {
      const proceed = dismissAction; cancelConfirm(); await proceed?.(); break;
    }
    case 'retry': start(); break;
  }
}
async function run(operation) {
  if (busy) return;
  busy = true;
  try { await operation(); }
  catch (error) { notify(error.message || 'Could not save your changes. Try again.'); }
  finally { busy = false; }
}
// Keep events on the nearest action, including taps on an SVG icon.
for (const root of [shell, overlay, $('#confirm')]) root.addEventListener('click', event=>{
  const button = event.target.closest('[data-action]');
  if (button && !button.disabled) run(()=>handle(button));
});
document.addEventListener('input', ({target})=>{
  if (target.id==='query') {
    route().text=target.value;
    page.scrollTop=0;
    observedImages.disconnect();
    $('#results').innerHTML=catalogResults(); loadPhotos(page);
  } else if (editor && target.name) {
    const slider = target.type==='range';
    editor.sample[target.name]=slider?Number(target.value):target.value;
    if (slider) $('output',target.parentElement).textContent=target.value;
    updateCommit();
  } else if (identity && target.name==='alias') {
    identity.alias=target.value;
    updateCommit();
  }
});
document.addEventListener('change', ({target})=>{
  if (target.id==='theme') {
    run(async ()=>{
      try { await commit('theme',{theme:target.value}); }
      finally { target.value=journal.theme; }
    });
  } else if (target.dataset.compare!==undefined) {
    compared[Number(target.dataset.compare)]=target.value;
    $('.sheet-body').innerHTML=comparison();
    loadPhotos(overlay);
  } else if (editor && target.name==='kind') {
    editor.sample.kind=target.value; updateCommit();
  }
});
document.addEventListener('keydown', event=>{
  if (event.key==='Enter' && event.target.tagName==='INPUT') event.target.blur();
  if (event.key!=='Escape' || busy) return;
  if (dismissAction) cancelConfirm();
  else if (!overlay.hidden) run(()=>handle({dataset:{action:'close'}}));
  else if (route().card) { route().card=null; draw('back'); }
  else if (route().search) run(()=>handle({dataset:{action:'search'}}));
});
function alignKeyboard() {
  const view = window.visualViewport;
  if (!view || view.scale !== 1) return;
  const root = document.documentElement;
  root.style.setProperty('--visible-top', view.offsetTop + 'px');
  root.style.setProperty('--visible-height', view.height + 'px');
}
window.visualViewport?.addEventListener('resize', alignKeyboard);
window.visualViewport?.addEventListener('scroll', alignKeyboard);
alignKeyboard();
async function start() {
  try {
    await commit('open');
    draw('launch');
  } catch {
    page.innerHTML = '<section class="empty"><h2>Could not open the catalog</h2><button class="primary" data-action="retry">Try again</button></section>';
  }
}
start();

