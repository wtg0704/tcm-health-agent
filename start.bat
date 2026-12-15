@echo off
setlocal EnableExtensions DisableDelayedExpansion
pushd "%~dp0" || exit /b 1
set "PYTHONUNBUFFERED=1"
set "PYTHONDONTWRITEBYTECODE=1"

rem Prefer the project environment when it can run both services.
set "TCM_PY="
if exist "%~dp0venv\Scripts\python.exe" call :check_python "%~dp0venv\Scripts\python.exe"
if not defined TCM_PY if exist "%~dp0.venv\Scripts\python.exe" call :check_python "%~dp0.venv\Scripts\python.exe"
if not defined TCM_PY for /f "delims=" %%I in ('where python.exe 2^>nul') do if not defined TCM_PY call :check_python "%%I"
if not defined TCM_PY (
    echo [ERROR] No Python interpreter has the required Agent dependencies.
    echo Install requirements.txt into the Python environment you use for this project.
    goto :failed
)
echo Python: "%TCM_PY%"
if /i "%~1"=="--check" goto :check_only

call :health api
if not errorlevel 1 goto :frontend

call :port_in_use 8001
if not errorlevel 1 (
    echo Port 8001 is occupied. Checking whether the Agent API becomes ready...
    call :wait_for api 10
    if not errorlevel 1 goto :frontend
    echo [ERROR] Port 8001 is occupied, but the Agent health endpoint did not respond.
    netstat -ano -p tcp | findstr /R /C:":8001 .*LISTENING"
    echo Check the process ID above and close the occupying service if appropriate.
    goto :failed
)

echo Starting the API on http://127.0.0.1:8001 ...
start "TCM Agent API" /min "%ComSpec%" /d /s /k ""%TCM_PY%" -m uvicorn backend.main:app --host 127.0.0.1 --port 8001"
call :wait_for api 150
if errorlevel 1 (
    echo [ERROR] Agent API did not become ready. See the TCM Agent API window.
    goto :failed
)

:frontend
call :health ui
if not errorlevel 1 goto :ready
call :port_in_use 8501
if not errorlevel 1 (
    echo Port 8501 is occupied. Checking whether Streamlit becomes ready...
    call :wait_for ui 10
    if not errorlevel 1 goto :ready
    echo [ERROR] Port 8501 is occupied, but Streamlit did not answer.
    netstat -ano -p tcp | findstr /R /C:":8501 .*LISTENING"
    goto :failed
)

echo Starting Streamlit on http://127.0.0.1:8501 ...
start "TCM Agent Web" /min "%ComSpec%" /d /s /k ""%TCM_PY%" -m streamlit run frontend/app.py --server.address 127.0.0.1 --server.port 8501 --server.headless true"
call :wait_for ui 45
if errorlevel 1 (
    echo [ERROR] Streamlit did not become ready. See the TCM Agent Web window.
    goto :failed
)

:ready
echo Agent API and Streamlit are responding.
echo Open http://127.0.0.1:8501
popd
pause
exit /b 0

:check_only
echo Python dependency preflight passed.
popd
exit /b 0

:failed
popd
pause
exit /b 1

:check_python
"%~1" -B -c "import importlib.util as u, sys; sys.exit(not all(u.find_spec(n) for n in ('uvicorn','streamlit','fastapi','sqlalchemy','langchain_core','langgraph','chromadb','sentence_transformers','openai','dotenv','plotly')))" >nul 2>&1
if not errorlevel 1 set "TCM_PY=%~1"
exit /b 0

:port_in_use
netstat -ano -p tcp | findstr /R /C:":%~1 .*LISTENING" >nul
exit /b %errorlevel%

:health
call :wait_for %~1 0
exit /b %errorlevel%

:wait_for
"%TCM_PY%" -B -c "import json, sys, time, urllib.request as r; api=sys.argv[1]=='api'; url='http://127.0.0.1:' + ('8001/api/health' if api else '8501/_stcore/health'); client=r.build_opener(r.ProxyHandler({})); end=time.monotonic()+int(sys.argv[2]); exec('while True:\n try:\n  with client.open(url,timeout=2) as res:\n   payload=res.read()\n  if (json.loads(payload).get(\'status\')==\'ok\' and json.loads(payload).get(\'service\') is not None) if api else payload.strip()==b\'ok\':\n   sys.exit(0)\n except (OSError, ValueError, AttributeError):\n  pass\n if time.monotonic()>=end:\n  sys.exit(1)\n time.sleep(1)')" %~1 %~2
exit /b %errorlevel%
