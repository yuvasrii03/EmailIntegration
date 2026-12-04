#Fetch from file
import json
import smtplib
from warnings import catch_warnings
from bs4 import BeautifulSoup
import os
import json
import base64
from email.message import EmailMessage
from email import policy
from email.parser import BytesParser
from google.oauth2.credentials import Credentials
from googleapiclient.discovery import build

from json2html import json2html
from pyasn1_modules.rfc5126 import ContentType

def fetch_unread_emails(token, limit=5):
    service = build("gmail", "v1", credentials=Credentials(token=token))
    os.makedirs("attachments", exist_ok=True)

    msgs = service.users().messages().list(
        userId="me", q="is:unread", maxResults=limit
    ).execute().get("messages", [])

    emails = []
    for m in msgs:
        raw = service.users().messages().get(userId="me", id=m["id"], format="raw").execute()["raw"]
        mail = BytesParser(policy=policy.default).parsebytes(base64.urlsafe_b64decode(raw))

        saved_files = []
        for att in mail.iter_attachments():
            name = att.get_filename()
            if name:
                file_path = os.path.join("attachments", f"{m['id']}_{os.path.basename(name)}")
                with open(file_path, "wb") as f:
                    f.write(att.get_payload(decode=True))
                saved_files.append(file_path)

        body_part = mail.get_body(preferencelist=("html", "plain"))
        body_text = body_part.get_content().strip() if body_part else ""

        emails.append({
            "subject": mail["subject"],
            "from": mail["from"],
            "body": body_text,
            "files": saved_files,
        })

        service.users().messages().modify(
            userId="me", id=m["id"], body={"removeLabelIds": ["UNREAD"]}
        ).execute()

    print(f"Fetched {len(emails)} unread email(s).")
    return emails

#Parse html and print output as json
def parse_html_table(data):
    parse_html = BeautifulSoup(data,"html.parser")

    #Parse html

    #Get headers
    header=[]

    for i in parse_html.find_all("th"):
        header.append(i.get_text(strip=True))

    #Get all rows and values in dicionary

    dictionary=[]

    for rows in parse_html.find_all("tr")[1:]:
        values=[]
        for cols in rows.find_all("td"):
            values.append(cols.get_text(strip=True))
        dictionary.append(dict(zip(header,values)))

    return dictionary

#Parse html and print output as json and save in a file
def parse_html_template(data):

    parse_html = BeautifulSoup(data,"html.parser")

    #Add /n if br tag present
    for i in parse_html.find_all("br"):
        i.replace_with("\n")

    #add : if not present

    for i in parse_html.find_all("tr"):
        c=i.find_all("td")
        if len(c) == 2:
            c[0].append(":")

    dictionary={}
    for rows in parse_html.get_text().splitlines():
        if ":" in rows:
            key,value = rows.split(":",1)
            if key.strip() and value.strip():
                dictionary[key.strip()] = value.strip()

    with open("jsonoutput.txt",'w')as f:
        json.dump(dictionary, f, indent=2)

    return dictionary

def parse_textfile(data):

    keyvalues={}
    parseddata=[]
    for i in data:
        line = i.strip()

        if not line or line.startswith("#") or "|" not in line:
            continue
        #Make header and assign each value
        parseddata.append({
            "Timestamp" : line.split("|")[0],
            "Status" : line.split("|")[1]
        })

        #SPLIT BY : AND MAKE AS EACH KEY VALUE PAIR
        key,value = line.split("|",1)

        if key.strip() and value.strip():
            keyvalues[key.strip()] = value.strip()
    print(keyvalues)
    return parseddata

def send_mail(body,attachment,contenttype):

    #Configurations from environment variable
    host = os.getenv("SMTP_HOST")
    port = int(os.getenv("SMTP_PORT", 587))
    user = os.getenv("SMTP_USER")
    password = os.getenv("SMTP_PASSWORD")

    #Assisgn all the values for email

    message = EmailMessage()
    message["Subject"]="Test Mail"
    message["To"] = "poojashanmuga@gmail.com"
    message["From"]="yuvasrii03@gmail.com"

    if contenttype == "tableformat":
        html_table = json2html.convert(json=body)
        message.set_content("Hi Team,\nPlease view this email in an HTML-capable client.")
        message.add_alternative(
            f"<html><body><p>Hi Team,<br>Please find the status of the server:</p>{html_table}</body></html>",
            subtype="html",
        )
    else:
        message.set_content(
            f"Hi Team/n Please find te status of the server/n{json.dumps(body, indent=2)}"
        )

    if attachment == True:
        with open("jsonoutput.txt", "rb") as f:#rb reads without decoding, r will convert to string
            message.add_attachment(
                f.read(),
                maintype="application",
                filename="server_details.json",
                subtype="json"
        )

    #send mail
    with smtplib.SMTP(host,port,timeout=30)as servers:
        servers.ehlo()
        servers.starttls()
        servers.ehlo()
        servers.login(user,password)
        servers.send_message(message)

def createIncidents(data,attachment,filepath=None):
    import requests

    #url = os.getenv("Servicenow_URL", "https://service-now.com").rstrip("/")
    #user = os.getenv("Servicenow_User", "admin")
    #password = os.getenv("Servicenow_Password")

    url = "https://dev505043.service-now.com"
    user = "admin"
    password = "ymFEr!-Y3G8v"

    complete_url=f"{url}/api/now/table/incident"
    htmldata = json2html.convert(json=data)

    payload={
        "short_description": f"Please find the server details{json.dumps(data)}",
        "description":"Server status",
        "work_notes": f"[code]{htmldata}[/code]",
        "urgency":1,
        "impact":1
    }

    try:
        response = requests.post(complete_url,auth=(user,password),json=payload,timeout=5)

        if response.status_code == 200 or response.status_code == 201:
            response = response.json()
            ticketid = response["result"]["number"]
            sysid = response["result"]["sys_id"]
            output =  f"Ticketid : {ticketid},sys_id : {sysid}"

            if attachment and filepath and os.path.exists(filepath):
                #filepath = "Samplelog.txt"
                with open(filepath, "rb") as f:
                    response_attachment = requests.post(
                        f"{url}/api/now/attachment/upload",
                        auth=(user,password),
                        data={"table_name": "incident", "table_sys_id": sysid},
                        files={"uploadFile": (os.path.basename(filepath), f)},
                    )
                if response_attachment.status_code == 200 or response_attachment.status_code == 201:
                    return  f"Successfully attached file /n create output : {output}"


            else:
                return output


        else:
            statuscode=response.status_code
            return f"Please find the status{statuscode}"

    except requests.exceptions.RequestException as err:
        return f"Connection Error: {err}"

#Close incident

def closeIncident(sys_id):

    import requests
    url = "https://dev505043.service-now.com"
    user = "admin"
    password = "ymFEr!-Y3G8v"
    sys_id = sys_id.split("sys_id")[1].replace(":", "").strip()
    complete_url = f"{url}/api/now/table/incident/{sys_id}"

    payload={
        "caller_id": "System Administrator",
        "assigned_to":"admin",
        "close_code":"Resolved- Fixed by Caller",
        "close_notes":"Testing ticket",
        "state":6 #6 is resolved, 2 is inprogress and 7 is closed
    }

    try:

        response = requests.patch(complete_url,auth=(user,password),json=payload,timeout=30)

        if(response.status_code not in (200 , 201)):
            print("Close Status:", response.status_code)
            print("Close Response:", response.text)
            return response.status_code
        else:
            return "Ticket closed"

    except requests.exceptions.RequestException as err:
        print(f"Connection Error: {err}")
        return err


#filepath="C:\\Users\\baska\\PycharmProjects\\AWS Billing_EmailIntegrations\\Tabledata.html"
filepath="C:\\Users\\baska\\PycharmProjects\\AWS Billing_EmailIntegrations\\Emaisample.html"
#filepath="Samplelog.txt"

# 5. Main Router: Inspect content and call the right parser
def process_file(content=None, filepath=None):
    if not content and filepath:
        with open(filepath, "r", encoding="utf-8") as f:
            content = f.read()

    lower_content = content.lower()

    # Check if file contains HTML tags
    if "<html" in lower_content or "<body" in lower_content or "<table" in lower_content:
        # Check if it has a proper table with headers (<th>)
        if "<table" in lower_content and "<th" in lower_content:
            print("Detected HTML Table -> calling parse_html_table")
            parsed_data = parse_html_table(content)
            attachment = False
            contenttype = "tableformat"
        else:
            print("Detected HTML without table headers -> calling parse_html_template")
            parsed_data = parse_html_template(content)
            attachment = True
            contenttype = "text"

    elif "<br" in lower_content:
        print("Detected HTML without table headers -> calling parse_html_template")
        parsed_data = parse_html_template(content)
        attachment = True
        contenttype = "text"
    else:
        print("Detected Plain Text -> calling parse_textfile")
        parsed_data = parse_textfile(content.splitlines())
        attachment=False
        contenttype="tableformat"

    #send mail
    send_mail(parsed_data, attachment, contenttype)

    #Create Incident
    output = createIncidents(parsed_data,attachment,filepath)
    #Close incident
    if isinstance(output, str) and "Ticketid" in output:
        result = closeIncident(output)
        print(result)
    return f"Data : {parsed_data},Ticket details :{output},closed : {result}"

if __name__ == '__main__':
    gmail_token = os.getenv("GMAIL_TOKEN")
    unread_emails = fetch_unread_emails(gmail_token, limit=5)

    for email in unread_emails:
        print(f"\n--- Processing Email: {email['subject']} ---")
        if email["files"]:
            for attached_path in email["files"]:
                process_file(filepath=attached_path)
        elif email["body"]:
            process_file(content=email["body"])

# Run for any file!
#result = process_file(filepath)
#print(result)




