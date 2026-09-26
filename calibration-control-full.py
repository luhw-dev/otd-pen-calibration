"""Local calibration transaction. Only changes the whole-screen calibration in one profile."""
import copy, datetime, json, pathlib, statistics, subprocess, sys

ROOT = pathlib.Path(__file__).resolve().parent
APPDATA = pathlib.Path.home() / 'Library/Application Support/OpenTabletDriver'
def find_cli():
    """OpenTabletDriver's console: $OTD_CLI, else the usual install locations,
    including version-named folders such as ~/Applications/OTD-0.6.7/."""
    import glob, os
    if os.environ.get('OTD_CLI'): return pathlib.Path(os.environ['OTD_CLI'])
    suffix='OpenTabletDriver.app/Contents/MacOS/OpenTabletDriver.Console'
    candidates=[pathlib.Path('/Applications')/suffix, pathlib.Path.home()/'Applications'/suffix]
    candidates+=map(pathlib.Path, sorted(glob.glob(str(pathlib.Path.home()/'Applications'/'*'/suffix))))
    return next((c for c in candidates if c.exists()), candidates[0])

CLI = find_cli()
STATE = ROOT / 'calibration-session-full'
FILTER = 'LocalTabletFilters.FullCalibration'

def cli(*args):
    p = subprocess.run([str(CLI), *map(str,args)], capture_output=True, text=True, timeout=15)
    if p.returncode or 'exception' in (p.stdout+p.stderr).lower():
        raise RuntimeError(p.stdout+p.stderr)
    return p.stdout

def profile(s):
    return next(x for x in s['Profiles'] if x['Tablet']=='XP-Pen Artist Ultra 16')

def ux_running():
    return subprocess.run(['pgrep','-f','OpenTabletDriver.UX'],capture_output=True).returncode==0

def installed():
    """O filtro esta gravado e ligado no arquivo que o daemon le ao iniciar?"""
    path=APPDATA/'settings.json'
    if not path.exists(): return False
    return any(f['Path']==FILTER and f['Enable'] for f in profile(json.loads(path.read_text()))['Filters'])

POSITION_FILTERS = {FILTER, 'LocalTabletFilters.LeftCalibration', 'LocalTabletFilters.RightCalibration'}
TABLET_AREA = {'Width':345.005,'Height':193.975,'X':172.5025,'Y':96.9875,'Rotation':0.0}
DISPLAY_SIZE = {'Width':1920.0,'Height':1080.0,'Rotation':0.0}

def same_mapping(a, b):
    """Os pontos valem enquanto a area da mesa e o tamanho da tela forem os mesmos.
    A posicao da tela no desktop nao entra: o filtro corrige antes da transformacao,
    em coordenadas da mesa, e reorganizar os monitores so move o destino."""
    size=lambda d:{k:d[k] for k in DISPLAY_SIZE}
    return a['Tablet']==b['Tablet'] and size(a['Display'])==size(b['Display'])

# Cada calibracao que ja esteve instalada fica guardada em calibrations/, numerada,
# para poder voltar a ela. Fora do git, como as demais medicoes deste painel.
VERSIONS = ROOT / 'calibrations'

def versions():
    VERSIONS.mkdir(exist_ok=True)
    found=[(int(p.name.split('-')[0]),p) for p in VERSIONS.glob('[0-9]*-*.json')]
    return [(n,p,json.loads(p.read_text())) for n,p in sorted(found)]

TILT = 'LocalTabletFilters.TiltCompensation'

def setting(p, path, prop):
    """Valor de uma propriedade de um filtro ligado, ou None."""
    f=next((f for f in p['Filters'] if f['Path']==path and f['Enable']),None)
    return next((x['Value'] for x in (f or {}).get('Settings',[]) if x['Property']==prop),None)

def state_of(p):
    """O que uma versao guarda: os pontos da posicao e os coeficientes da inclinacao.
    Uma mede a outra — a posicao e medida com a inclinacao ja compensada — entao
    so fazem sentido juntas."""
    points=setting(p,FILTER,'CalibrationJson'); tilt=setting(p,TILT,'CoefficientsJson')
    return {'points':json.loads(points) if points else None,'tilt':json.loads(tilt) if tilt else None}

def installed_state():
    path=APPDATA/'settings.json'
    if not path.exists(): return {'points':None,'tilt':None}
    return state_of(profile(json.loads(path.read_text())))

def same(v, state): return v['points']==state['points'] and v.get('tilt')==state['tilt']

def record(snap, note):
    """Guarda uma versao; se a mesma calibracao ja esta guardada, devolve a existente."""
    existing=versions()
    snap={**snap,'tilt':snap.get('tilt')}
    for n,_,v in existing:
        if same(v,snap): return n,False
    n=(existing[-1][0] if existing else 0)+1
    stamp=datetime.datetime.fromisoformat(snap['measured']).strftime('%Y%m%d-%H%M')
    (VERSIONS/f'{n:03d}-{stamp}.json').write_text(json.dumps({**snap,'note':note},indent=2)+'\n')
    return n,True

def save_current(note):
    """Guarda o que esta instalado agora, antes que algo o substitua."""
    state=installed_state()
    if not state['points']: return None
    s=json.loads((APPDATA/'settings.json').read_text()); a=profile(s)['AbsoluteModeSettings']
    return record({'measured':datetime.datetime.now().astimezone().isoformat(timespec='seconds'),
                   'area':{'Tablet':a['Tablet'],'Display':a['Display']},**state},note)

def set_setting(p, path, prop, value):
    entry=next((f for f in p['Filters'] if f['Path']==path),None)
    if not entry: return False
    rest=[x for x in entry.get('Settings',[]) if x['Property']!=prop]
    entry['Settings']=rest+[{'Property':prop,'Value':value}]
    return True

def install(snap):
    """Troca a calibracao (pontos e inclinacao), preservando o resto das configuracoes."""
    cli('savesettings',STATE/'current.json')
    s=json.loads((STATE/'current.json').read_text()); p=profile(s)
    if not same_mapping(p['AbsoluteModeSettings'],snap['area']):
        raise ValueError('A area da mesa ou o tamanho da tela mudou desde essa calibracao; os pontos nao valem mais. Recalibre.')
    for f in p['Filters']:
        if f['Path'] in POSITION_FILTERS: f['Enable']=False
    # No lugar onde ja estava: trocar de versao nao deve reordenar o pipeline.
    entry=next((f for f in p['Filters'] if f['Path']==FILTER),None)
    if not entry: entry={'Path':FILTER}; p['Filters'].append(entry)
    entry.update({'Settings':[{'Property':'CalibrationJson','Value':json.dumps(snap['points'])}],'Enable':True})
    # Versoes sem inclinacao desligam a compensacao: foram medidas sem ela.
    tilt=snap.get('tilt')
    if not set_setting(p,TILT,'CoefficientsJson',json.dumps(tilt) if tilt else '') and tilt:
        raise RuntimeError('Essa versao usa a compensacao de inclinacao, mas o plugin TiltCompensation nao esta no perfil.')
    set_setting(p,TILT,'RecordPath','')
    (STATE/'restore.json').write_text(json.dumps(s,indent=2))
    cli('loadsettings',STATE/'restore.json');cli('savedefaultsettings')
    if not same(snap,installed_state()): raise RuntimeError('A calibracao nao chegou ao arquivo de configuracao.')

COUNTS_PER_PX = (69001/1920, 38795/1080)
COUNTS_PER_MM = 200

def presses(csv):
    """Cada encostada da gravacao do driver: posicao crua (normalizada) e inclinacao,
    pela mediana do trecho firme — o comeco e o fim de um toque escorregam."""
    import statistics
    rows=[list(map(float,l.split(','))) for l in pathlib.Path(csv).read_text().splitlines() if l[:1].isdigit()]
    rows=[r for r in rows if not r[4]]
    if not rows: return []
    top=max(r[3] for r in rows); out=[]; cur=[]
    for r in rows+[[rows[-1][0]+1000,0,0,0,0,0,0]]:
        if r[3]>top*.08 and (not cur or r[0]-cur[-1][0]<60): cur.append(r); continue
        if len(cur)>=3:
            firm=[q for q in cur if q[3]>=statistics.median(q[3] for q in cur)*.5] or cur
            m=lambda k:statistics.median(q[k] for q in firm)
            out.append({'x':m(1)/69001,'y':m(2)/38795,'tilt':[m(5),m(6)]})
        cur=[r] if r[3]>top*.08 else []
    return out

def edge_weight(pos, extent):
    """Igual ao filtro: a menos de ~16 mm da borda a mesa repete a ultima inclinacao
    do eixo, que costuma continuar certa; so nos ultimos milimetros (14 a 10) a
    correcao desliza para a pegada de referencia."""
    mm=min(pos,extent-pos)/COUNTS_PER_MM
    return max(0.0,min(1.0,(mm-10)/4))

def lean(tilt):
    import math
    a,b=math.tan(math.radians(tilt[0])),math.tan(math.radians(tilt[1])); n=math.sqrt(1+a*a+b*b)
    return a/n,b/n

def tilt_features(tilt, x=.5, y=.5, ref=(0,0)):
    """Os mesmos termos do filtro: f(lean) - f(referencia), linear e quadratico (para
    frente e para tras podem deslocar diferente). Perto da borda o lean de cada eixo
    desliza para o da pegada de referencia, onde a correcao e zero."""
    l=lean(tilt); r=lean(ref)
    wx=edge_weight(x*69001,69001); wy=edge_weight(y*38795,38795)
    lx=r[0]+(l[0]-r[0])*wx; ly=r[1]+(l[1]-r[1])*wy
    f=lambda a,b:[a,b,a*a,b*b,a*b]
    return [p-q for p,q in zip(f(lx,ly),f(*r))]

def fit_grips(tilt_targets, samples, csv):
    """Duas etapas, gravadas pelo driver na mesma ordem em que o app as pediu.

    Inclinacao: em cruzes no miolo da tela, cada toque numa pegada diferente, todos
    mirando o mesmo ponto. A leitura da mesa nao depende da inclinacao (medido em
    26/09), mas o ponto onde o olho ve a ponta depende — paralaxe e o lado por onde a
    ponta conica encosta. Na mesma cruz, leitura - media = M . (f - media). So o miolo
    serve: perto da borda a mesa congela a inclinacao de um eixo.

    Posicao: as nove cruzes de sempre; cada toque e corrigido pela inclinacao e a
    media corrigida e o que o mapa de posicao ajusta.
    Devolve M e as amostras de posicao corrigidas, ou None se nao der para medir."""
    import math
    found=presses(csv)
    if not found: return None
    i=0
    def match(groups):
        nonlocal i
        out=[]
        for s in groups:
            group=[]
            for x,y in s.get('taps',[]):
                tx,ty=x,1-y
                while i<len(found) and math.hypot(found[i]['x']-tx,found[i]['y']-ty)>.01: i+=1
                if i==len(found): return None
                group.append(found[i]); i+=1
            out.append(group)
        return out
    tilt_taps=match(tilt_targets); pos_taps=match(samples)
    if tilt_taps is None or pos_taps is None: return None
    # A mesa para de medir em 60 graus: um toque travado ali tem inclinacao
    # desconhecida e so confundiria o ajuste.
    valid=lambda g:max(abs(g['tilt'][0]),abs(g['tilt'][1]))<59
    rows=[]
    for group in tilt_taps:
        group=[g for g in group if valid(g)]
        if len(group)<3: continue
        fs=[tilt_features(g['tilt'],g['x'],g['y']) for g in group]  # miolo: peso 1, referencia some na media
        fm=[sum(f[k] for f in fs)/len(fs) for k in range(5)]
        mx=sum(g['x'] for g in group)/len(group)*69001; my=sum(g['y'] for g in group)/len(group)*38795
        rows+=[([f[k]-fm[k] for k in range(5)],g['x']*69001-mx,g['y']*38795-my) for g,f in zip(group,fs)]
    if len(rows)<8: return None
    # Um pouco de ridge: um termo que as pegadas quase nao variaram fica perto de zero
    # em vez de explodir em cima de meio pixel de tremor.
    ridge=.002*len(rows)
    def solve(k):
        A=[[sum(r[0][i]*r[0][j] for r in rows)+(ridge if i==j else 0) for j in range(5)]+[sum(r[0][i]*r[k] for r in rows)] for i in range(5)]
        for c in range(5):
            piv=max(range(c,5),key=lambda r:abs(A[r][c])); A[c],A[piv]=A[piv],A[c]
            for r in range(5):
                if r!=c:
                    f=A[r][c]/A[c][c]; A[r]=[x-f*y for x,y in zip(A[r],A[c])]
        return [A[i][5]/A[i][i] for i in range(5)]
    M=[solve(1),solve(2)]
    off=lambda f,row:sum(c*v for c,v in zip(row,f))
    px=lambda dx,dy:math.hypot(dx/COUNTS_PER_PX[0],dy/COUNTS_PER_PX[1])
    rms=lambda v:math.sqrt(sum(e*e for e in v)/len(v))
    before=[px(r[1],r[2]) for r in rows]
    after=[px(r[1]-off(r[0],M[0]),r[2]-off(r[0],M[1])) for r in rows]
    # A referencia e a pegada de desenho, lida nos toques de posicao onde cada eixo da
    # inclinacao e confiavel (fora das faixas da borda).
    import statistics
    pos_all=[g for grp in pos_taps for g in grp if valid(g)]
    def ref_axis(k,extent):
        vals=[g['tilt'][k] for g in pos_all if edge_weight(g['x' if k==0 else 'y']*extent,extent)>=1]
        return statistics.median(vals) if vals else 0
    ref=(ref_axis(0,69001),ref_axis(1,38795))
    corrected=[]
    for s,group in zip(samples,pos_taps):
        group=[g for g in group if valid(g)] or group
        c=[(g['x']-off(tilt_features(g['tilt'],g['x'],g['y'],ref),M[0])/69001,
            g['y']-off(tilt_features(g['tilt'],g['x'],g['y'],ref),M[1])/38795) for g in group]
        # Mediana, como sem inclinacao: sobrevive a um toque torto.
        xs=sorted(q[0] for q in c); ys=sorted(q[1] for q in c)
        corrected.append({**s,'x':xs[len(xs)//2],'y':1-ys[len(ys)//2]})
    return {'coefficients':M+[list(ref)],'rmsBeforePx':rms(before),'rmsAfterPx':rms(after),
            'taps':len(rows),'reference':list(ref),'samples':corrected}

def set_recording(path):
    """Liga ou desliga o gravador so na memoria do daemon; nunca vai para o arquivo."""
    cli('savesettings',STATE/'current.json')
    s=json.loads((STATE/'current.json').read_text())
    if not set_setting(profile(s),TILT,'RecordPath',path):
        raise RuntimeError('O plugin TiltCompensation nao esta no perfil do OpenTabletDriver.')
    (STATE/'recording.json').write_text(json.dumps(s,indent=2))
    cli('loadsettings',STATE/'recording.json')

def points(samples):
    if len(samples)!=9: raise ValueError('Sao necessarios nove pontos.')
    rows=[]
    for i,s in enumerate(samples):
        tx=[.04,.5,.96][i%3]; ty=[.92,.5,.08][i//3]
        if abs(s['targetX']-tx)>1e-5 or abs(s['targetY']-ty)>1e-5:
            raise ValueError('Sequencia de alvos invalida.')
        if abs(s['x']-tx)>.04 or abs(s['y']-ty)>.04:
            raise ValueError('Toque distante do alvo; nada foi salvo.')
        rows.append([s['x'],1-s['y'],tx,1-ty])
    for a,b,c in [(0,1,4),(0,4,3),(1,2,5),(1,5,4),(3,4,7),(3,7,6),(4,5,8),(4,8,7)]:
        cross=(rows[b][0]-rows[a][0])*(rows[c][1]-rows[a][1])-(rows[b][1]-rows[a][1])*(rows[c][0]-rows[a][0])
        if cross<.03:raise ValueError('Grade de calibracao inconsistente.')
    return rows

def main(action, source=None, *rest):
    STATE.mkdir(exist_ok=True)
    if action=='begin':
        if (STATE/'pending').exists(): raise RuntimeError('Existe uma calibracao pendente; use rollback antes de reiniciar.')
        cli('savesettings',STATE/'before.json')
        s=json.loads((STATE/'before.json').read_text()); p=profile(s); a=p['AbsoluteModeSettings']
        if not same_mapping(a,{'Tablet':TABLET_AREA,'Display':DISPLAY_SIZE}):
            raise ValueError('O mapeamento mudou. A calibracao precisa ser ajustada antes de continuar.')
        save_current('guardada antes de recalibrar')
        backup=STATE/('before-'+datetime.datetime.now().strftime('%Y%m%d-%H%M%S')+'.json')
        backup.write_text(json.dumps(s,indent=2))
        archive=STATE/('run-'+datetime.datetime.now().strftime('%Y%m%d-%H%M%S'))
        archive.mkdir(exist_ok=True)
        for name in ['samples.json','checks.json','candidate.json','validation.json','grips.csv','grips.json','tilt-targets.json','checks.csv']:
            if (STATE/name).exists(): (STATE/name).rename(archive/name)
        measurement=copy.deepcopy(s)
        for f in profile(measurement)['Filters']:
            if f['Path'] in POSITION_FILTERS: f['Enable']=False
        # A inclinacao de cada toque vem do driver. Durante a medicao a compensacao fica
        # desligada, para o app e a gravacao verem a mesma leitura crua.
        set_setting(profile(measurement),TILT,'CoefficientsJson','')
        set_setting(profile(measurement),TILT,'RecordPath',str(STATE/'grips.csv'))
        (STATE/'measurement.json').write_text(json.dumps(measurement,indent=2))
        (STATE/'pending').write_text('Recalibration in progress; restore before.json on cancel.')
        if ux_running():
            # A janela do OTD mantem sua propria copia das configuracoes e grava ao
            # sair. Foi assim que a calibracao de 15/09 01:27 sumiu um minuto depois.
            print('Aviso: a janela do OpenTabletDriver esta aberta com uma copia antiga. '
                  'Ao terminar, feche e reabra o OpenTabletDriver antes de usar Salvar nela.')
        try: cli('loadsettings',STATE/'measurement.json')
        except Exception:
            main('rollback')
            raise
    elif action=='apply':
        samples=json.loads(pathlib.Path(source).read_text())
        before=json.loads((STATE/'before.json').read_text())
        cli('savesettings',STATE/'current.json')
        if json.loads((STATE/'current.json').read_text())!=json.loads((STATE/'measurement.json').read_text()):
            raise ValueError('As configuracoes mudaram durante a medicao. Reinicie a calibracao.')
        # Pegadas variadas no miolo ensinam a inclinacao; a posicao usa os toques ja
        # corrigidos por ela. Sem essa etapa, vale a mediana do app, sem inclinacao.
        tilt_targets=json.loads((STATE/'tilt-targets.json').read_text()) if (STATE/'tilt-targets.json').exists() else None
        grips=(fit_grips(tilt_targets,samples,STATE/'grips.csv')
               if tilt_targets and (STATE/'grips.csv').exists() and all(s.get('taps') for s in samples) else None)
        if grips:
            (STATE/'grips.json').write_text(json.dumps(grips,indent=2))
            samples=grips['samples']
        coords=points(samples)
        after=copy.deepcopy(before); p=profile(after)
        for f in p['Filters']:
            if f['Path'] in POSITION_FILTERS: f['Enable']=False
        entry=next((f for f in p['Filters'] if f['Path']==FILTER),None)
        if not entry: entry={'Path':FILTER}; p['Filters'].append(entry)
        entry.update({'Settings':[{'Property':'CalibrationJson','Value':json.dumps(coords)}],'Enable':True})
        # A verificacao tambem fica gravada, para diagnosticar se ela falhar.
        set_setting(p,TILT,'RecordPath',str(STATE/'checks.csv'))
        # Sem pegadas medidas, a posicao foi medida sem compensacao e fica sem ela.
        set_setting(p,TILT,'CoefficientsJson',json.dumps(grips['coefficients']) if grips else '')
        (STATE/'candidate.json').write_text(json.dumps(after,indent=2))
        (STATE/'pending').write_text('Temporary correction: rollback if validation fails.')
        cli('loadsettings',STATE/'candidate.json')
        print('Ajuste temporario aplicado; aguardando verificacao.'
              +(f" Pegadas: {grips['rmsBeforePx']:.1f}px de diferenca entre elas, {grips['rmsAfterPx']:.1f}px depois da inclinacao." if grips else ''))
    elif action=='commit':
        samples=json.loads(pathlib.Path(source).read_text())
        errors=[((s['x']-s['targetX'])*1920, (s['y']-s['targetY'])*1080) for s in samples]
        if len(samples)!=5: raise ValueError('Sao necessarios cinco pontos de verificacao.')
        distances=[(x*x+y*y)**.5 for x,y in errors]
        rms=(sum(d*d for d in distances)/len(distances))**.5
        # O limite antigo de 5px era maior que o erro que a calibracao corrige. O
        # rms media o tremor dos cinco toques; o maximo ainda barra um ponto solto.
        if rms>2.5 or max(distances)>5:
            main('rollback')
            raise ValueError(f'A verificacao nao confirmou o alinhamento (rms {rms:.1f}px, '
                             f'maximo {max(distances):.1f}px). O ajuste anterior foi restaurado.')
        # Para de gravar antes de persistir: o caminho da gravacao nunca vai para o arquivo.
        final=json.loads((STATE/'candidate.json').read_text()); set_setting(profile(final),TILT,'RecordPath','')
        (STATE/'candidate.json').write_text(json.dumps(final,indent=2))
        cli('loadsettings',STATE/'candidate.json')
        cli('savedefaultsettings')
        if not installed():
            main('rollback');raise RuntimeError('A calibracao nao chegou ao arquivo de configuracao. Nada foi mantido.')
        (STATE/'pending').unlink(missing_ok=True)
        (STATE/'validation.json').write_text(json.dumps({'errorsPx':errors,'rmsPx':rms,'maxPx':max(distances)},indent=2))
        # O snapshot acompanha cada calibracao aprovada. Escrito a mao, ficaria para
        # tras na proxima recalibracao, e restore reinstalaria a antiga por cima.
        candidate=profile(json.loads((STATE/'candidate.json').read_text()))
        area=candidate['AbsoluteModeSettings']
        snap={'measured':datetime.datetime.now().astimezone().isoformat(timespec='seconds'),
              'validation':{'rmsPx':rms,'maxPx':max(distances)},
              'area':{'Tablet':area['Tablet'],'Display':area['Display']},
              **state_of(candidate)}
        (ROOT/'calibration-installed.json').write_text(json.dumps({
            '_':'Calibracao aprovada deste painel. Reinstale com: python3 calibration-control-full.py restore',
            **snap},indent=2)+'\n')
        n,_=record({**snap,'samples':json.loads((STATE/'samples.json').read_text()),'checks':samples},
                   'medida pelo app de calibracao')
        print(f'Calibracao salva e verificada (rms {rms:.1f}px, maximo {max(distances):.1f}px). Guardada como versao {n}.'
              +(' Feche e reabra o OpenTabletDriver para a janela dele nao sobrescrever.' if ux_running() else ''))
    elif action=='restore':
        # Reinstala a calibracao aprovada dentro das configuracoes atuais, sem
        # desfazer nada que tenha sido mudado depois. Usar quando a janela do
        # OpenTabletDriver sobrescrever o arquivo.
        if not (ROOT/'calibration-installed.json').exists():
            raise FileNotFoundError('Nenhuma calibracao aprovada neste painel ainda. Rode o app de calibracao primeiro; '
                                    'examples/ tem medicoes de outra unidade apenas como referencia.')
        snap=json.loads((ROOT/'calibration-installed.json').read_text())
        install(snap)
        print(f"Calibracao de {snap['measured'][:10]} reinstalada (rms {snap['validation']['rmsPx']:.1f}px).")
    elif action=='versions' and source=='json':
        current=installed_state()
        print(json.dumps([{'number':n,'measured':v['measured'],'note':v.get('note',''),'tilt':bool(v.get('tilt')),
                           'rmsPx':v.get('validation',{}).get('rmsPx'),'installed':same(v,current)}
                          for n,_,v in versions()]))
    elif action=='versions':
        current=installed_state()
        if not versions(): print('Nenhuma versao guardada ainda.')
        for n,_,v in versions():
            check=f"verificacao rms {v['validation']['rmsPx']:.1f}px" if 'validation' in v else 'sem verificacao'
            mark='*' if same(v,current) else ' '
            tilt='inclinacao' if v.get('tilt') else '          '
            print(f"{mark} {n:>3}  {v['measured'][:16].replace('T',' ')}  {check:<26}{tilt}  {v.get('note','')}")
        if current['points'] and not any(same(v,current) for *_,v in versions()):
            print('  A calibracao instalada agora nao esta guardada; use "save" para guardar.')
    elif action=='save':
        result=save_current(' '.join(filter(None,[source,*rest])) or 'guardada a mao')
        if not result: raise RuntimeError('Nao ha calibracao completa instalada para guardar.')
        n,new=result
        print(f'Guardada como versao {n}.' if new else f'Ja estava guardada como versao {n}.')
    elif action=='use':
        if (STATE/'pending').exists(): raise RuntimeError('Existe uma calibracao em andamento; termine ou use rollback antes.')
        chosen=next((v for n,_,v in versions() if str(n)==str(source).lstrip('v')),None)
        if not chosen: raise ValueError(f'Versao {source} nao existe. Veja a lista com: versions')
        if same(chosen,installed_state()): print(f'A versao {source} ja e a instalada.'); return
        previous=save_current('guardada automaticamente ao trocar de versao')
        install(chosen)
        print(f"Versao {source} ({chosen['measured'][:10]}) instalada."
              +(f' A anterior continua disponivel como versao {previous[0]}.' if previous else ''))
    elif action=='tilt-record' and source=='start':
        csv=STATE/('tilt-'+datetime.datetime.now().strftime('%Y%m%d-%H%M%S')+'.csv')
        set_recording(str(csv)); (STATE/'tilt-recording').write_text(str(csv)); print(csv)
    elif action=='tilt-record' and source=='stop':
        set_recording('')
        marker=STATE/'tilt-recording'
        if marker.exists(): print(marker.read_text()); marker.unlink()
    elif action=='grip-check':
        # Erro que cada pegada deixa, ja com a calibracao instalada, e a inclinacao que
        # a mesa informou em cada toque (congelada perto da borda?).
        import math
        spots=json.loads(pathlib.Path(rest[0]).read_text()); found=presses(source)
        labels=['centro','esquerda 4cm','esquerda 1,5cm','direita 4cm','topo 4cm','topo 1,5cm','baixo 4cm']
        grips=['em pe','p/ voce','p/ topo','p/ esq','p/ dir']
        i=0; lines=['Erro de cada pegada (px, x/y) e a inclinacao lida:']; detail=[]
        for n,s in enumerate(spots):
            cells=[]
            for k,(x,y) in enumerate(s['taps']):
                while i<len(found) and math.hypot(found[i]['x']-x,found[i]['y']-(1-y))>.01: i+=1
                t=found[i]['tilt'] if i<len(found) else [float('nan')]*2; i+=1
                ex=(x-s['targetX'])*1920; ey=-(y-s['targetY'])*1080
                detail.append({'spot':labels[n],'grip':grips[k],'errorPx':[ex,ey],'tilt':t})
                cells.append(f"{grips[k]} {ex:+.1f}/{ey:+.1f} ({t[0]:+.0f},{t[1]:+.0f})")
            lines.append(f"{labels[n]:>15}: "+'   '.join(cells))
        (STATE/'grip-check-result.json').write_text(json.dumps(detail,indent=2))
        print('\n'.join(lines))
    elif action=='verify':
        print('Calibracao completa instalada e ligada.' if installed()
              else 'A calibracao completa NAO esta no arquivo de configuracao.')
        return 0 if installed() else 1
    elif action=='rollback':
        if (STATE/'pending').exists():
            cli('loadsettings',STATE/'before.json');cli('savedefaultsettings');(STATE/'pending').unlink()
    else:raise ValueError('Acao invalida')

if __name__=='__main__':
    try: main(*sys.argv[1:])
    except Exception as e: print(str(e),file=sys.stderr);sys.exit(1)
