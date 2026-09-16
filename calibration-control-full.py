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

def main(action, source=None):
    STATE.mkdir(exist_ok=True)
    if action=='begin':
        if (STATE/'pending').exists(): raise RuntimeError('Existe uma calibracao pendente; use rollback antes de reiniciar.')
        cli('savesettings',STATE/'before.json')
        s=json.loads((STATE/'before.json').read_text()); p=profile(s); a=p['AbsoluteModeSettings']
        if a['Tablet']!={'Width':345.005,'Height':193.975,'X':172.5025,'Y':96.9875,'Rotation':0.0} or a['Display']!={'Width':1920.0,'Height':1080.0,'X':960.0,'Y':1402.0,'Rotation':0.0}:
            raise ValueError('O mapeamento mudou. A calibracao precisa ser ajustada antes de continuar.')
        backup=STATE/('before-'+datetime.datetime.now().strftime('%Y%m%d-%H%M%S')+'.json')
        backup.write_text(json.dumps(s,indent=2))
        archive=STATE/('run-'+datetime.datetime.now().strftime('%Y%m%d-%H%M%S'))
        archive.mkdir(exist_ok=True)
        for name in ['samples.json','checks.json','candidate.json','validation.json']:
            if (STATE/name).exists(): (STATE/name).rename(archive/name)
        measurement=copy.deepcopy(s)
        for f in profile(measurement)['Filters']:
            if f['Path'] in POSITION_FILTERS: f['Enable']=False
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
        samples=json.loads(pathlib.Path(source).read_text()); coords=points(samples)
        before=json.loads((STATE/'before.json').read_text())
        cli('savesettings',STATE/'current.json')
        if json.loads((STATE/'current.json').read_text())!=json.loads((STATE/'measurement.json').read_text()):
            raise ValueError('As configuracoes mudaram durante a medicao. Reinicie a calibracao.')
        after=copy.deepcopy(before); p=profile(after)
        p['Filters']=[f for f in p['Filters'] if f['Path']!=FILTER]
        for f in p['Filters']:
            if f['Path'] in POSITION_FILTERS: f['Enable']=False
        p['Filters'].append({'Path':FILTER,'Settings':[{'Property':'CalibrationJson','Value':json.dumps(coords)}],'Enable':True})
        (STATE/'candidate.json').write_text(json.dumps(after,indent=2))
        (STATE/'pending').write_text('Temporary correction: rollback if validation fails.')
        cli('loadsettings',STATE/'candidate.json')
        print('Ajuste temporario aplicado; aguardando verificacao.')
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
        cli('savedefaultsettings')
        if not installed():
            main('rollback');raise RuntimeError('A calibracao nao chegou ao arquivo de configuracao. Nada foi mantido.')
        (STATE/'pending').unlink(missing_ok=True)
        (STATE/'validation.json').write_text(json.dumps({'errorsPx':errors,'rmsPx':rms,'maxPx':max(distances)},indent=2))
        # O snapshot acompanha cada calibracao aprovada. Escrito a mao, ficaria para
        # tras na proxima recalibracao, e restore reinstalaria a antiga por cima.
        candidate=profile(json.loads((STATE/'candidate.json').read_text()))
        points=next(f for f in candidate['Filters'] if f['Path']==FILTER)['Settings'][0]['Value']
        area=candidate['AbsoluteModeSettings']
        (ROOT/'calibration-installed.json').write_text(json.dumps({
            '_':'Calibracao aprovada deste painel. Reinstale com: python3 calibration-control-full.py restore',
            'measured':datetime.datetime.now().astimezone().isoformat(timespec='seconds'),
            'validation':{'rmsPx':rms,'maxPx':max(distances)},
            'area':{'Tablet':area['Tablet'],'Display':area['Display']},
            'points':json.loads(points)},indent=2)+'\n')
        print(f'Calibracao salva e verificada (rms {rms:.1f}px, maximo {max(distances):.1f}px).'
              +(' Feche e reabra o OpenTabletDriver para a janela dele nao sobrescrever.' if ux_running() else ''))
    elif action=='restore':
        # Reinstala a calibracao aprovada dentro das configuracoes atuais, sem
        # desfazer nada que tenha sido mudado depois. Usar quando a janela do
        # OpenTabletDriver sobrescrever o arquivo.
        if not (ROOT/'calibration-installed.json').exists():
            raise FileNotFoundError('Nenhuma calibracao aprovada neste painel ainda. Rode o app de calibracao primeiro; '
                                    'examples/ tem medicoes de outra unidade apenas como referencia.')
        snap=json.loads((ROOT/'calibration-installed.json').read_text())
        cli('savesettings',STATE/'current.json')
        s=json.loads((STATE/'current.json').read_text()); p=profile(s)
        a=p['AbsoluteModeSettings']
        if a['Tablet']!=snap['area']['Tablet'] or a['Display']!=snap['area']['Display']:
            raise ValueError('O mapeamento mudou desde a calibracao; os pontos salvos nao valem mais. Recalibre.')
        p['Filters']=[f for f in p['Filters'] if f['Path']!=FILTER]
        for f in p['Filters']:
            if f['Path'] in POSITION_FILTERS: f['Enable']=False
        p['Filters'].append({'Path':FILTER,'Settings':[{'Property':'CalibrationJson','Value':json.dumps(snap['points'])}],'Enable':True})
        (STATE/'restore.json').write_text(json.dumps(s,indent=2))
        cli('loadsettings',STATE/'restore.json');cli('savedefaultsettings')
        if not installed(): raise RuntimeError('A calibracao nao chegou ao arquivo de configuracao.')
        print(f"Calibracao de {snap['measured'][:10]} reinstalada (rms {snap['validation']['rmsPx']:.1f}px).")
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
