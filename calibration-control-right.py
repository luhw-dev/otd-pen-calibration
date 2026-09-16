"""Local calibration transaction. Only changes the right-side filter in one profile."""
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
STATE = ROOT / 'calibration-session-right'
FILTER = 'LocalTabletFilters.RightCalibration'

def cli(*args):
    p = subprocess.run([str(CLI), *map(str,args)], capture_output=True, text=True, timeout=15)
    if p.returncode or 'exception' in (p.stdout+p.stderr).lower():
        raise RuntimeError(p.stdout+p.stderr)
    return p.stdout

def profile(s):
    return next(x for x in s['Profiles'] if x['Tablet']=='XP-Pen Artist Ultra 16')

def coefficient(samples):
    # Each contact provides intended and observed display-normalized X.
    estimates = [(s['targetX']-s['x'])/((s['x']-.75)/.25) for s in samples]
    c = statistics.median(estimates)
    residuals = [(s['x']+c*((s['x']-.75)/.25)-s['targetX'])*1920 for s in samples]
    if len(samples)!=9 or any(abs(s['x']-s['targetX'])>0.04 for s in samples):
        raise ValueError('Toques fora dos alvos. Repita com a ponta no centro de cada cruz.')
    if abs(c*345.005)>10 or max(abs(e) for e in residuals)>4:
        raise ValueError('Os toques variaram demais para um ajuste horizontal seguro. Nada foi salvo.')
    return c*345.005, residuals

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
            if f['Path']==FILTER: f['Enable']=False
        (STATE/'measurement.json').write_text(json.dumps(measurement,indent=2))
        (STATE/'pending').write_text('Recalibration in progress; restore before.json on cancel.')
        try: cli('loadsettings',STATE/'measurement.json')
        except Exception:
            main('rollback')
            raise
    elif action=='apply':
        samples=json.loads(pathlib.Path(source).read_text()); mm, errors=coefficient(samples)
        before=json.loads((STATE/'before.json').read_text())
        cli('savesettings',STATE/'current.json')
        if json.loads((STATE/'current.json').read_text())!=json.loads((STATE/'measurement.json').read_text()):
            raise ValueError('As configuracoes mudaram durante a medicao. Reinicie a calibracao.')
        after=copy.deepcopy(before); p=profile(after)
        p['Filters']=[f for f in p['Filters'] if f['Path']!=FILTER]
        p['Filters'].append({'Path':FILTER,'Settings':[{'Property':'RightEdgeCorrectionMm','Value':mm}],'Enable':True})
        (STATE/'candidate.json').write_text(json.dumps(after,indent=2))
        (STATE/'pending').write_text('Temporary correction: rollback if validation fails.')
        cli('loadsettings',STATE/'candidate.json')
        print(json.dumps({'correctionMm':mm,'fitResidualsPx':errors}))
    elif action=='commit':
        samples=json.loads(pathlib.Path(source).read_text())
        errors=[(s['x']-s['targetX'])*1920 for s in samples]
        if len(samples)!=3 or max(abs(e) for e in errors)>4:
            main('rollback');raise ValueError('A verificacao nao confirmou o alinhamento. O ajuste anterior foi restaurado.')
        cli('savedefaultsettings');(STATE/'pending').unlink(missing_ok=True)
        (STATE/'validation.json').write_text(json.dumps({'errorsPx':errors},indent=2))
        print('Calibracao salva. Centro e lado esquerdo preservados.')
    elif action=='rollback':
        if (STATE/'pending').exists():
            cli('loadsettings',STATE/'before.json');cli('savedefaultsettings');(STATE/'pending').unlink()
    else:raise ValueError('Acao invalida')

if __name__=='__main__':
    try: main(*sys.argv[1:])
    except Exception as e: print(str(e),file=sys.stderr);sys.exit(1)
