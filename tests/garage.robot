*** Settings ***
Library    SSHLibrary

*** Variables ***
# Any resolvable-looking name: the schema demands a dot, nothing resolves it.
${S3_HOST}    s3.ns8-ci.test
${WEB_HOST}    garage.ns8-ci.test
${FILES_HOST}    files.ns8-ci.test

*** Test Cases ***
Check if garage is installed correctly
    ${output}  ${rc} =    Execute Command    add-module ${IMAGE_URL} 1
    ...    return_rc=True
    Should Be Equal As Integers    ${rc}  0
    &{output} =    Evaluate    ${output}
    Set Suite Variable    ${module_id}    ${output.module_id}

Check if garage can be configured
    ${rc} =    Execute Command
    ...    api-cli run module/${module_id}/configure-module --data '{"s3_host":"${S3_HOST}","web_enabled":true,"web_host":"${WEB_HOST}","http2https":false,"lets_encrypt":false,"domains":[{"domain":"${FILES_HOST}","bucket":"files"}]}'
    ...    return_rc=True  return_stdout=False
    Should Be Equal As Integers    ${rc}  0

Check if garage configuration reads back
    ${output}  ${rc} =    Execute Command    api-cli run module/${module_id}/get-configuration --data '{}'
    ...    return_rc=True
    Should Be Equal As Integers    ${rc}  0
    ${config} =    Evaluate    json.loads('''${output}''')    modules=json
    Should Be Equal    ${config}[s3_host]    ${S3_HOST}
    Should Be Equal    ${config}[web_host]    ${WEB_HOST}
    Should Be True    ${config}[web_enabled]
    Should Be Equal    ${config}[domains][0][domain]    ${FILES_HOST}

Check if garage works as expected
    # The web admin UI answers on the admin route
    ${rc} =    Execute Command    bash -c 'for i in $(seq 1 60); do curl -k -s -o /dev/null -f --resolve ${WEB_HOST}:443:127.0.0.1 https://${WEB_HOST}/ui/ && exit 0; sleep 5; done; exit 1'
    ...    return_rc=True  return_stdout=False
    Should Be Equal As Integers    ${rc}  0
    # The S3 API answers too: its AccessDenied error without credentials
    ${rc} =    Execute Command    bash -c 'for i in $(seq 1 60); do curl -k -s --resolve ${S3_HOST}:443:127.0.0.1 https://${S3_HOST}/ | grep -q AccessDenied && exit 0; sleep 5; done; exit 1'
    ...    return_rc=True  return_stdout=False
    Should Be Equal As Integers    ${rc}  0
    # A file hosting domain is routed to its (empty) bucket: Garage's own 404
    ${rc} =    Execute Command    bash -c 'for i in $(seq 1 60); do curl -k -s --resolve ${FILES_HOST}:443:127.0.0.1 https://${FILES_HOST}/ | grep -q NoSuchKey && exit 0; sleep 5; done; exit 1'
    ...    return_rc=True  return_stdout=False
    Should Be Equal As Integers    ${rc}  0

Check if garage metrics are exposed
    # /metrics needs no token (metrics_require_token = false)
    ${rc} =    Execute Command    bash -c 'for i in $(seq 1 60); do curl -k -s -o /dev/null -f --resolve ${WEB_HOST}:443:127.0.0.1 https://${WEB_HOST}/metrics && exit 0; sleep 5; done; exit 1'
    ...    return_rc=True  return_stdout=False
    Should Be Equal As Integers    ${rc}  0

Check if garage is removed correctly
    ${rc} =    Execute Command    remove-module --no-preserve ${module_id}
    ...    return_rc=True  return_stdout=False
    Should Be Equal As Integers    ${rc}  0
