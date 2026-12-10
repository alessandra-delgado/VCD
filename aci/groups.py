"""Prints the ACI definition of a container group (JSON, which is valid YAML): groups.py iperf|bench"""
import base64, json, os, sys
E = os.environ

def container(name, image, command, mem, cpu, env=None, mounts=None, port=None):
    p = {"image": image, "command": command,
         "resources": {"requests": {"cpu": cpu, "memoryInGB": mem}}}
    if env: p["environmentVariables"] = [{"name": k, "value": v} for k, v in env.items()]
    if mounts: p["volumeMounts"] = [{"name": k, "mountPath": v} for k, v in mounts.items()]
    if port: p["ports"] = [{"protocol": "TCP", "port": port}]
    return {"name": name, "properties": p}

def group(name, port, containers, volumes=()):
    return {"apiVersion": "2023-05-01", "location": E["LOC"], "name": name,
            "type": "Microsoft.ContainerInstance/containerGroups",
            "properties": {"osType": "Linux", "restartPolicy": "Never", "subnetIds": [{"id": E["SUBNET"]}],
                           "ipAddress": {"type": "Private", "ports": [{"protocol": "TCP", "port": port}]},
                           "volumes": list(volumes), "containers": containers}}

def script(path):      # without Windows line endings
    return base64.b64encode(open(path, "rb").read().replace(b"\r\n", b"\n")).decode()

if sys.argv[1] == "iperf":
    g = group("vcd-iperf", 5201, [container("iperf", E["BENCH_IMAGE"],
        ["timeout", "57600", "bash", "-c", "while true; do iperf3 -s; sleep 1; done"], 2, cpu=1, port=5201)])
else:
    side = lambda n: ["bash", "/scripts/sidecar.sh", n]
    sc = {"SCENARIOS": E["SCENARIOS"]}          # the sidecars need to know which test runs
    shared = {"scripts": "/scripts", "ctl": "/ctl"}
    bench_env = {"PREFIX": E["PREFIX"], "SCENARIOS": E["SCENARIOS"], "IPERF_SERVER": E["IPERF_SERVER"], "TESTDIR": "/data",
                 "NOTES": f"Azure Container Instances, {E['LOC']}, bench 4 vCPU 8 GB, app 0.5 vCPU 2 GB, db 0.3 vCPU 2 GB, load 0.2 vCPU 0.5 GB"}
    for v in ("QUICK", "RUNS", "DUR", "TESTS", "FIO_SIZE", "IOZ_SIZE", "UB_ITER"):
        if E.get(v): bench_env[v] = E[v]
    # ACI caps each container at its CPU *request*: a limit of 4 over a request of 1 was accepted but not applied
    # (cfs_quota = 1 CPU). So bench requests its 4 CPUs and the rest shares what the 6-core quota leaves.
    g = group("vcd-bench", 8080, [
        container("bench", E["BENCH_IMAGE"], ["bash", "/scripts/bench-run.sh"], 8, cpu=4, env=bench_env,
                  mounts={**shared, "data": "/data", "results": "/bench/results"}),
        container("app", E["APP_IMAGE"], side("app"), 2, cpu=0.5, mounts=shared, port=8080, env={**sc,
            "SPRING_DATASOURCE_URL": "jdbc:mysql://127.0.0.1:3306/authdb?useSSL=false&allowPublicKeyRetrieval=true&serverTimezone=UTC",
            "SPRING_DATASOURCE_USERNAME": "appuser", "SPRING_DATASOURCE_PASSWORD": "apppassword"}),
        container("db", "mysql:8.3", side("db"), 2, cpu=0.3, mounts=shared, env={**sc,
            "MYSQL_ROOT_PASSWORD": "rootpassword", "MYSQL_DATABASE": "authdb",
            "MYSQL_USER": "appuser", "MYSQL_PASSWORD": "apppassword"}),
        container("load", E["APP_IMAGE"], side("load"), 0.5, cpu=0.2, mounts=shared, env=sc),
    ], [{"name": "ctl", "emptyDir": {}}, {"name": "data", "emptyDir": {}},
        {"name": "scripts", "secret": {"bench-run.sh": script("aci/bench-run.sh"),
                                       "sidecar.sh": script("aci/sidecar.sh"), "load.sh": script("load.sh")}},
        {"name": "results", "azureFile": {"shareName": "results", "storageAccountName": E["SA"],
                                          "storageAccountKey": E["SA_KEY"]}}])
print(json.dumps(g, indent=1))
