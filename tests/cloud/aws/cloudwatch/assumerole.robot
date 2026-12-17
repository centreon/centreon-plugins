*** Settings ***
Documentation       AWS awscli custom mode AssumeRole

Resource            ${CURDIR}${/}..${/}..${/}..${/}resources/import.resource

Suite Setup         Ctn Generic Suite Setup
Suite Teardown      Ctn Generic Suite Teardown
Test Timeout        120s


*** Variables ***
${CMD}      ${CENTREON_PLUGINS} --plugin=cloud::aws::cloudwatch::plugin
...         --custommode=awscli --region=eu-west --mode=list-metrics
...         --aws-role-arn=arn:aws:iam::123456789012:role/centreon
...         --command=${CURDIR}${/}assumerole_bin${/}mock_aws


*** Test Cases ***
AWS awscli AssumeRole ${tc}
    [Tags]    cloud    aws    cloudwatch    assumerole
    ${command}    Catenate
    ...    ${CMD}
    ...    ${extraoptions}

    Ctn Run Command And Check Result As Strings    ${command}    ${expected_result}

    Examples:
    ...    tc
    ...    extraoptions
    ...    expected_result
    ...    --
    ...    1
    ...    --aws-access-key=key --aws-secret-key=secret
    ...    List metrics: [Namespace = AWS/EC2][Dimensions = Name=InstanceId,Value=i-0123456789abcdef0][Metric = CPUUtilization][Dimension Metric = CPUUtilization InstanceId:i-0123456789abcdef0]
    ...    2
    ...    --aws-profile=profile
    ...    List metrics: [Namespace = AWS/EC2][Dimensions = Name=InstanceId,Value=i-0123456789abcdef0][Metric = CPUUtilization][Dimension Metric = CPUUtilization InstanceId:i-0123456789abcdef0]
