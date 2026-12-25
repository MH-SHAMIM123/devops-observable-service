# kind rollout and rollback proof

Cluster: `kind-devops-task`  
Namespace: `devops-task`  
Image policy: both tagged images were built locally and loaded into kind.

## Initial deployment

```text
> kubectl rollout status deployment/devops-observable-service -n devops-task --timeout=180s
Waiting for deployment "devops-observable-service" rollout to finish: 0 of 2 updated replicas are available...
Waiting for deployment "devops-observable-service" rollout to finish: 1 of 2 updated replicas are available...
deployment "devops-observable-service" successfully rolled out

> kubectl get pods -n devops-task -o wide
NAME                                         READY   STATUS    RESTARTS   AGE   IP           NODE                        NOMINATED NODE   READINESS GATES
devops-observable-service-7895b58c99-88h65   1/1     Running   0          10s   10.244.0.5   devops-task-control-plane   <none>           <none>
devops-observable-service-7895b58c99-nq42p   1/1     Running   0          10s   10.244.0.6   devops-task-control-plane   <none>           <none>

> kubectl port-forward -n devops-task service/devops-observable-service 18080:80
GET / -> {"message":"Hello from DevOps Task!","status":"running","version":"1.0.0"}
GET /health -> {"status":"healthy","uptime":28.278,"version":"1.0.0","env":"kubernetes"}
```

## Rolling update to 1.1.0

```text
> kubectl set image deployment/devops-observable-service app=devops-observable-service:1.1.0 -n devops-task
deployment.apps/devops-observable-service image updated

> kubectl rollout status deployment/devops-observable-service -n devops-task --timeout=180s
Waiting for deployment "devops-observable-service" rollout to finish: 1 out of 2 new replicas have been updated...
Waiting for deployment "devops-observable-service" rollout to finish: 1 out of 2 new replicas have been updated...
Waiting for deployment "devops-observable-service" rollout to finish: 1 out of 2 new replicas have been updated...
Waiting for deployment "devops-observable-service" rollout to finish: 1 old replicas are pending termination...
Waiting for deployment "devops-observable-service" rollout to finish: 1 old replicas are pending termination...
Waiting for deployment "devops-observable-service" rollout to finish: 1 old replicas are pending termination...
deployment "devops-observable-service" successfully rolled out

> kubectl get deployment devops-observable-service -n devops-task -o wide
NAME                        READY   UP-TO-DATE   AVAILABLE   AGE     CONTAINERS   IMAGES                            SELECTOR
devops-observable-service   2/2     2            2           3m49s   app          devops-observable-service:1.1.0   app=devops-observable-service

> kubectl port-forward -n devops-task service/devops-observable-service 18080:80
GET / -> {"message":"Hello from DevOps Task!","status":"running","version":"1.1.0"}
GET /health -> {"status":"healthy","uptime":27.512,"version":"1.1.0","env":"kubernetes"}
```

The Deployment uses `maxUnavailable: 0`, and the completed rollout reported both replicas available (`2/2`).

## Rollback to 1.0.0

```text
> kubectl rollout undo deployment/devops-observable-service -n devops-task
Warning: resource deployments/devops-observable-service was previously managed with 'kubectl apply'. Rolling back will not update the kubectl.kubernetes.io/last-applied-configuration annotation, which may cause unexpected behavior on future 'kubectl apply' operations. Consider using 'kubectl apply' with your previous configuration file instead.
deployment.apps/devops-observable-service rolled back

> kubectl rollout status deployment/devops-observable-service -n devops-task --timeout=180s
Waiting for deployment "devops-observable-service" rollout to finish: 1 out of 2 new replicas have been updated...
Waiting for deployment "devops-observable-service" rollout to finish: 1 out of 2 new replicas have been updated...
Waiting for deployment "devops-observable-service" rollout to finish: 1 out of 2 new replicas have been updated...
Waiting for deployment "devops-observable-service" rollout to finish: 1 old replicas are pending termination...
Waiting for deployment "devops-observable-service" rollout to finish: 1 old replicas are pending termination...
Waiting for deployment "devops-observable-service" rollout to finish: 1 old replicas are pending termination...
deployment "devops-observable-service" successfully rolled out

> kubectl get deployment devops-observable-service -n devops-task -o wide
NAME                        READY   UP-TO-DATE   AVAILABLE   AGE     CONTAINERS   IMAGES                            SELECTOR
devops-observable-service   2/2     2            2           4m50s   app          devops-observable-service:1.0.0   app=devops-observable-service

> kubectl port-forward -n devops-task service/devops-observable-service 18080:80
GET / -> {"message":"Hello from DevOps Task!","status":"running","version":"1.0.0"}
GET /health -> {"status":"healthy","uptime":33.735,"version":"1.0.0","env":"kubernetes"}
```
